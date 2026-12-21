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

enum RadarMenuCommand { case select, coverage, hide }

// Keep parent callbacks and full scan results out of retained native menus.
struct RadarMenuSignal {
    let command: Binding<RadarMenuCommand?>
    let selected: Bool
    let filing: URL?
    let timing: [String]
}

extension View {
    func radarChartMenu(symbol: String, isin: String?, name: String, signal: RadarMenuSignal? = nil) -> some View {
        modifier(RadarChartMenu(symbol: symbol, isin: isin, name: name, signal: signal))
    }
}

private struct RadarChartMenu: ViewModifier {
    @Environment(\.openURL) private var openURL
    @AppStorage(RadarChartProvider.preferenceKey) private var provider = RadarChartProvider.yahoo
    @State private var opening = false
    @State private var failedProvider: RadarChartProvider?
    let symbol: String
    let isin: String?
    let name: String
    let signal: RadarMenuSignal?

    func body(content: Content) -> some View {
        content
            .contextMenu {
                quickActions
                Divider()
                if let signal {
                    Button { signal.command.wrappedValue = .coverage } label: {
                        RadarMenuLabel("News & Rumors", "newspaper", .blue)
                    }
                    if let filing = signal.filing {
                        Link(destination: filing) { RadarMenuLabel("Open SEC Filing", "doc.text", .orange) }
                    }
                    Divider()
                }
                chartButton(provider)
                ForEach(RadarChartProvider.allCases.filter { $0 != provider }) { site in
                    chartButton(site)
                }
                if let signal {
                    Divider()
                    ForEach(signal.timing, id: \.self) { Text($0) }
                    if signal.filing != nil {
                        Button(role: .destructive) { signal.command.wrappedValue = .hide } label: {
                            RadarMenuLabel("Remove from Radar", "eye.slash", .red)
                        }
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

    private var quickActions: some View {
        ControlGroup {
            if let signal {
                let title = signal.selected ? "Refresh Radar Chart" : "Show in Radar Chart"
                Button { signal.command.wrappedValue = .select } label: {
                    RadarMenuLabel(title, signal.selected ? "arrow.clockwise" : "chart.xyaxis.line", .teal)
                }
                .help(title)
            }
            copyButton("Copy Ticker", "number", .blue, symbol)
            copyButton("Copy Company Name", "building.2", .indigo, name)
            copyButton("Copy Search Keyword", "text.magnifyingglass", .purple,
                       RadarSearchKeyword.from(companyName: name, symbol: symbol))
            if let isin, !isin.isEmpty {
                copyButton("Copy ISIN", "barcode", .orange, isin)
            }
        }
        #if os(macOS)
        .controlGroupStyle(.palette)
        #else
        .controlGroupStyle(.compactMenu)
        #endif
    }

    private func copyButton(_ title: String, _ icon: String, _ color: Color, _ value: String) -> some View {
        Button { Self.copy(value) } label: { RadarMenuLabel(title, icon, color) }
            .help(title)
    }

    private static func copy(_ value: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        #else
        UIPasteboard.general.string = value
        #endif
    }

    private func chartButton(_ site: RadarChartProvider) -> some View {
        let available = site.isAvailable(symbol: symbol, isin: isin)
        let reason = site == .yahoo ? "unsupported ticker" : "ISIN required"
        let suffix = available ? "" : " (\(reason))"
        let color: Color = switch site {
        case .yahoo: .purple
        case .langSchwarz: .blue
        case .tradegate: .green
        }
        return Button { openChart(site) } label: {
            RadarMenuLabel("Open in \(site.rawValue)\(suffix)", site == provider ? "star" : "arrow.up.right.square", color)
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

private struct RadarMenuLabel: View {
    let title: String
    let icon: Image

    init(_ title: String, _ symbol: String, _ color: Color) {
        self.title = title
        #if os(macOS)
        if let source = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            let ink = NSColor(color)
            let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { bounds in
                let scale = 16 / max(source.size.width, source.size.height)
                let rect = bounds.insetBy(dx: (18 - source.size.width * scale) / 2,
                                          dy: (18 - source.size.height * scale) / 2)
                source.draw(in: rect)
                ink.setFill()
                bounds.fill(using: .sourceAtop)
                return true
            }
            image.isTemplate = false
            icon = Image(nsImage: image)
            return
        }
        #else
        if let source = UIImage(systemName: symbol) {
            icon = Image(uiImage: source.withTintColor(UIColor(color), renderingMode: .alwaysOriginal))
            return
        }
        #endif
        icon = Image(systemName: symbol)
    }

    var body: some View {
        Label { Text(title) } icon: { icon.renderingMode(.original) }
            .labelStyle(.titleAndIcon)
    }
}
