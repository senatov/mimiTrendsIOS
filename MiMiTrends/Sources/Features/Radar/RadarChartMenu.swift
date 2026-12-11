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
                if provider.isAvailable(symbol: symbol, isin: isin) {
                    Button("Open in \(provider.rawValue)", systemImage: "arrow.up.right.square", action: openChart)
                        .disabled(opening)
                }
                items
            }
            .accessibilityActions {
                if provider.isAvailable(symbol: symbol, isin: isin) {
                    Button("Open in \(provider.rawValue)", action: openChart)
                        .disabled(opening)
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

    private func openChart() {
        guard !opening else { return }
        let selected = provider
        opening = true
        Task {
            defer { opening = false }
            if let url = await selected.chartURL(symbol: symbol, isin: isin) {
                openURL(url) { accepted in
                    if !accepted { failedProvider = selected }
                }
            } else {
                failedProvider = selected
            }
        }
    }
}
