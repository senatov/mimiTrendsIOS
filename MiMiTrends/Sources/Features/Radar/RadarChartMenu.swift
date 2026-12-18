import SwiftUI

enum RadarChartProvider: String, CaseIterable, Identifiable {
    static let preferenceKey = "radar.chartProvider.v1"

    case yahoo = "Yahoo Finance"
    case langSchwarz = "Lang & Schwarz"
    case tradegate = "Tradegate BSX"

    var id: Self { self }

    func isAvailable(symbol: String, isin: String?) -> Bool {
        switch self {
        case .yahoo: MarketCandidateFilter.supportsYahooBars(symbol: symbol)
        case .langSchwarz, .tradegate:
            isin?.range(of: "^[A-Z]{2}[A-Z0-9]{9}[0-9]$", options: .regularExpression) != nil
        }
    }

    nonisolated func chartURL(symbol: String, isin: String?) async -> URL? {
        switch self {
        case .yahoo:
            return URL(string: "https://finance.yahoo.com/quote")?
                .appending(component: symbol).appending(path: "chart/")
        case .langSchwarz:
            guard let isin else { return nil }
            return await LSChartInstrumentResolver.shared.chartURL(forISIN: isin)
        case .tradegate:
            guard let isin, let url = URL(string: "https://www.tradegatebsx.com/orderbuch.php?isin=\(isin)") else {
                return nil
            }
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3)
            request.setValue("text/html", forHTTPHeaderField: "Accept")
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  String(decoding: data, as: UTF8.self).contains("intraday/\(isin).png") else { return nil }
            return url
        }
    }
}

extension View {
    func radarChartMenu<Items: View>(symbol: String, isin: String?, @ViewBuilder items: () -> Items) -> some View {
        modifier(RadarChartMenu(symbol: symbol, isin: isin, items: items()))
    }
}

private struct RadarChartMenu<Items: View>: ViewModifier {
    @Environment(\.openURL) private var openURL
    @AppStorage(RadarChartProvider.preferenceKey) private var provider = RadarChartProvider.yahoo
    @State private var opening = false
    @State private var failedProvider: RadarChartProvider?
    let symbol: String
    let isin: String?
    let items: Items

    func body(content: Content) -> some View {
        content
            .contextMenu {
                items
                Divider()
                chartButton(provider)
                Menu("Other Chart Sites", systemImage: "globe") {
                    ForEach(RadarChartProvider.allCases.filter { $0 != provider }) { site in
                        chartButton(site)
                    }
                }
            }
            .menuOrder(.fixed)
            .accessibilityActions {
                ForEach(RadarChartProvider.allCases) { site in
                    chartButton(site)
                }
            }
            .alert("Chart unavailable", isPresented: Binding(
                get: { failedProvider != nil },
                set: { if !$0 { failedProvider = nil } }
            ), presenting: failedProvider) { _ in
                Button("OK", role: .cancel) {}
            } message: { failed in
                Text("Could not open the chart for \(symbol) in \(failed.rawValue).")
            }
    }

    private func chartButton(_ site: RadarChartProvider) -> some View {
        let available = site.isAvailable(symbol: symbol, isin: isin)
        let reason = site == .yahoo ? "unsupported ticker" : "ISIN required"
        let suffix = available ? "" : " (\(reason))"
        return Button("Open in \(site.rawValue)\(suffix)", systemImage: "arrow.up.right.square") {
            openChart(site)
        }
        .disabled(opening || !available)
    }

    private func openChart(_ selected: RadarChartProvider) {
        guard !opening else { return }
        opening = true
        Task { @MainActor in
            defer { opening = false }
            guard let url = await selected.chartURL(symbol: symbol, isin: isin) else {
                failedProvider = selected
                return
            }
            let accepted = await RadarChartLink.open { completion in
                openURL(url, completion: completion)
            }
            if !accepted { failedProvider = selected }
        }
    }
}

enum RadarChartLink {
    // AppKit may call the completion on a background queue.
    @MainActor static func open(_ launch: (@escaping @Sendable (Bool) -> Void) -> Void) async -> Bool {
        await withCheckedContinuation { continuation in
            launch { accepted in continuation.resume(returning: accepted) }
        }
    }
}
