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
    let details: [String]
}

extension View {
    func radarChartMenu(symbol: String, isin: String?, name: String, signal: RadarMenuSignal? = nil) -> some View {
        modifier(RadarChartMenu(symbol: symbol, isin: isin, name: name, signal: signal))
    }
}

private struct RadarChartMenu: ViewModifier {
    @Environment(\.openURL) private var openURL
    @AppStorage(RadarChartProvider.preferenceKey) private var provider = RadarChartProvider.yahoo
    @State private var showingInfo = false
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
                Divider()
                Button { Self.copy(details) } label: {
                    RadarMenuLabel("Copy Stock Details", "doc.on.doc", .blue)
                }
                #if !os(macOS)
                shareAction
                infoAction
                #endif
                if let signal, signal.filing != nil {
                    Divider()
                    Button(role: .destructive) { signal.command.wrappedValue = .hide } label: {
                        RadarMenuLabel("Remove from Radar", "eye.slash", .red)
                    }
                }
            }
            .menuOrder(.fixed)
            .accessibilityActions {
                ForEach(RadarChartProvider.allCases) { site in
                    chartButton(site)
                }
            }
            .alert("Stock Information", isPresented: $showingInfo) {
                Button("Copy Details") { Self.copy(details) }
                Button("Done", role: .cancel) {}
            } message: {
                Text(details)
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

    private var details: String {
        var lines = [name, "Ticker: \(symbol)"]
        if let isin, !isin.isEmpty { lines.append("ISIN: \(isin)") }
        if let signal { lines.append(contentsOf: signal.details) }
        return lines.joined(separator: "\n")
    }

    private var shareAction: some View {
        #if os(macOS)
        let text = details
        return Button {
            guard let view = NSApp.keyWindow?.contentView else { return }
            let point = view.convert(view.window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
            NSSharingServicePicker(items: [text]).show(relativeTo: NSRect(origin: point, size: .zero),
                                                       of: view, preferredEdge: .minY)
        } label: {
            RadarMenuLabel("Share Stock Details…", "square.and.arrow.up", .purple, quick: true)
        }
        .help("Share Stock Details")
        #else
        ShareLink(item: details) {
            RadarMenuLabel("Share Stock Details…", "square.and.arrow.up", .purple, quick: true)
        }
        .help("Share Stock Details")
        #endif
    }

    private var infoAction: some View {
        Button { showingInfo = true } label: {
            RadarMenuLabel("Get Info", "info.circle", .teal, quick: true)
        }
        .help("Get Info")
    }

    private var quickActions: some View {
        #if os(macOS)
        ControlGroup { quickButtons }.controlGroupStyle(.palette)
        #else
        quickButtons
        #endif
    }

    @ViewBuilder private var quickButtons: some View {
        if let signal {
            let title = signal.selected ? "Refresh Radar Chart" : "Show in Radar Chart"
            Button { signal.command.wrappedValue = .select } label: {
                RadarMenuLabel(title, signal.selected ? "arrow.clockwise" : "chart.xyaxis.line", .teal, quick: true)
            }
            .help(title)
        }
        copyButton("Copy Ticker", "number", .blue, symbol)
        copyButton("Copy Company Name", "building.2", .indigo, name)
        copyButton("Copy Search Keyword", "text.magnifyingglass", .purple,
                   RadarSearchKeyword.from(companyName: name, symbol: symbol))
        copyButton("Copy ISIN", "barcode", .orange, isin ?? "")
            .disabled(isin?.isEmpty != false)
        #if os(macOS)
        shareAction
        infoAction
        #endif
    }

    private func copyButton(_ title: String, _ icon: String, _ color: Color, _ value: String) -> some View {
        Button { Self.copy(value) } label: { RadarMenuLabel(title, icon, color, quick: true) }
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

    init(_ title: String, _ symbol: String, _ color: Color, quick: Bool = false) {
        self.title = title
        #if os(macOS)
        if let image = RadarMenuArtwork.image(symbol, color: color, quick: quick) {
            icon = Image(nsImage: image)
            return
        }
        #else
        let configuration = UIImage.SymbolConfiguration(textStyle: .body, scale: quick ? .medium : .small)
        if let source = UIImage(systemName: symbol, withConfiguration: configuration) {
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

#if os(macOS)
@MainActor
private enum RadarMenuArtwork {
    private struct Key: Hashable {
        let symbol: String
        let color: Color
        let quick: Bool
    }

    private static var cache: [Key: NSImage] = [:]

    static func image(_ symbol: String, color: Color, quick: Bool) -> NSImage? {
        let key = Key(symbol: symbol, color: color, quick: quick)
        if let image = cache[key] { return image }
        guard let source = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) else { return nil }
        let configuration = NSImage.SymbolConfiguration(pointSize: quick ? 16 : 13, weight: quick ? .light : .semibold)
        let glyph = source.withSymbolConfiguration(configuration) ?? source
        let ink = NSColor(color)
        // Resolve colors when AppKit draws the menu so cached symbols follow appearance changes.
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { bounds in
            let limit: CGFloat = quick ? 14 : 18
            let scale = min(1, limit / max(glyph.size.width, glyph.size.height))
            let rect = bounds.insetBy(dx: (bounds.width - glyph.size.width * scale) / 2,
                                      dy: (bounds.height - glyph.size.height * scale) / 2)
            let dark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let rgb = ink.usingColorSpace(.sRGB) ?? ink
            let contrast = rgb.blended(withFraction: dark ? 0.30 : 0.24, of: dark ? .white : .black) ?? rgb
            let tint = quick ? contrast.blended(withFraction: 0.34, of: dark ? .lightGray : .darkGray) : nil
            glyph.draw(in: rect)
            (tint ?? contrast).setFill()
            bounds.fill(using: .sourceAtop)
            return true
        }
        image.isTemplate = false
        cache[key] = image
        return image
    }
}
#endif

#if os(macOS)
@MainActor
final class RadarMenuHints: NSObject {
    static let shared = RadarMenuHints()
    private weak var root: NSMenu?
    private var timer: Timer?
    private var title: String?
    private var since = ProcessInfo.processInfo.systemUptime
    private let label = NSTextField(labelWithString: "")
    private lazy var panel: NSPanel = {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1)
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        let background = NSVisualEffectView()
        background.material = .toolTip
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 6
        label.font = .toolTipsFont(ofSize: 0)
        background.addSubview(label)
        panel.contentView = background
        return panel
    }()

    func start(_ menu: NSMenu) {
        guard let group = menu.items.first?.submenu, group.presentationStyle == .palette,
              group.items.contains(where: { $0.title == "Copy Ticker" }) else { return }
        if let root { stop(root) }
        root = menu
        for item in group.items { item.toolTip = item.title }
        let poll = Timer(timeInterval: 0.06, target: self, selector: #selector(update), userInfo: nil, repeats: true)
        timer = poll
        RunLoop.main.add(poll, forMode: .common)
        RunLoop.main.add(poll, forMode: .eventTracking)
    }

    func stop(_ menu: NSMenu) {
        guard menu === root else { return }
        timer?.invalidate()
        timer = nil
        title = nil
        panel.orderOut(nil)
        root = nil
    }

    @objc private func update() {
        let items = root?.items.first?.submenu?.items ?? []
        let mouse = NSEvent.mouseLocation
        let current = items.first { $0.accessibilityFrame().contains(mouse) || $0.isHighlighted }?.title
        let now = ProcessInfo.processInfo.systemUptime
        if current != title {
            panel.orderOut(nil)
            title = current
            since = now
        }
        guard let current, now - since > 0.35, !panel.isVisible else { return }
        label.stringValue = current
        label.sizeToFit()
        label.setFrameOrigin(NSPoint(x: 8, y: 4))
        var rect = NSRect(x: mouse.x + 8, y: mouse.y + 20,
                          width: label.frame.width + 16, height: label.frame.height + 8)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) {
            rect.origin.x = min(rect.minX, screen.visibleFrame.maxX - rect.width)
            if rect.maxY > screen.visibleFrame.maxY { rect.origin.y = mouse.y - rect.height - 20 }
        }
        panel.setFrame(rect, display: true)
        panel.orderFrontRegardless()
    }
}
#endif
