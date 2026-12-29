import SwiftUI

/// Keeps quote signals and primary-listing candles separate and opens quote signals on their own venue.
struct RadarInstrumentChart: View {
    let symbol: String
    let companyName: String
    let companyMetadata: RadarCompanyMetadata?
    let signal: ScanResult?
    let insiderTrades: [InsiderTrade]
    let candidateISIN: String?
    let currencyRates: DisplayCurrencyRates?
    let displayCurrency: String
    let refreshID: Int
    let providersReady: Bool
    let yahooEnabled: Bool
    let providerRevision: Int
    @State private var retryID = 0
    @State private var listing: (instrument: String, ticker: String)?
    private var resolvedSymbol: String? { listing?.instrument == symbol ? listing?.ticker : nil }
    @State private var resolutionError: String?
    @State private var showingQuotes = true
    @State private var showingSignalFocus = true
    @AppStorage("chart.range.v1") private var rangeRaw = RadarChartRange.oneDay.rawValue

    #if os(macOS) && (DEBUG || DEVELOPER_ID_DMG)
    @AppStorage(ScalableCLI.enabledKey) private var scalableEnabled = false
    #endif

    #if os(macOS)
    @State private var resources = RadarResourceHistory()
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            #if os(macOS) && (DEBUG || DEVELOPER_ID_DMG)
            if scalableEnabled, let signal, let isin = signal.instrumentISIN ?? candidateISIN {
                RadarScalableQuote(isin: isin, signal: signal, rates: currencyRates).id(isin)
            }
            #endif
            InsiderBadge(filings: insiderTrades, currencyRates: currencyRates, displayCurrency: displayCurrency)
            chart
                #if os(macOS)
                .environment(resources)
                #endif
        }
    }

    @ViewBuilder
    private var chart: some View {
        if !symbol.hasPrefix("LS:") {
            candles(symbol: symbol, signal: signal)
        } else {
            VStack(spacing: 4) {
                HStack(spacing: 8) {
                    TrendsActionButton(title: "Candles", systemImage: "chart.bar.xaxis", glass: true,
                                       tint: showingQuotes ? .blue : .purple) { showingQuotes = false }
                        .disabled(!yahooEnabled)
                    TrendsActionButton(title: "L&S quotes", systemImage: "waveform.path", glass: true,
                                       tint: showingQuotes ? .purple : .blue) { showingQuotes = true }
                    if !showingQuotes, let resolvedSymbol {
                        Text("\(symbol) L&S instrument · \(resolvedSymbol) candles")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                if showingQuotes || !yahooEnabled {
                    LSQuoteHistoryChart(symbol: symbol, ticker: resolvedSymbol ?? symbol, companyName: companyName, refreshID: refreshID,
                        range: Binding(get: { RadarChartRange(rawValue: rangeRaw) ?? .oneDay },
                                       set: { rangeRaw = $0.rawValue }),
                        signal: signal, showingSignalFocus: $showingSignalFocus)
                } else if let resolvedSymbol {
                    // L&S execution prices belong to another venue; do not plot them as primary-listing trade prices.
                    candles(symbol: resolvedSymbol, signal: nil)
                } else if let resolutionError {
                    VStack {
                        ContentUnavailableView("Candles unavailable", systemImage: "chart.bar.xaxis",
                            description: Text(resolutionError + " L&S quotes remain available above."))
                        TrendsActionButton(title: "Retry candles", systemImage: "arrow.clockwise") { retryID += 1 }
                    }
                } else {
                    ProgressView("Finding the candle listing…").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .task(id: "\(symbol)|\(providersReady)|\(yahooEnabled)|\(providerRevision)|\(retryID)") {
                listing = nil
                resolutionError = nil
                guard providersReady, yahooEnabled else { return }
                do {
                    if showingQuotes { try await Task.sleep(for: .milliseconds(350)) }
                    let result = try await LSChartInstrumentResolver.shared.resolve(symbol)
                    guard !Task.isCancelled else { return }
                    listing = (symbol, result)
                } catch {
                    guard !Task.isCancelled else { return }
                    resolutionError = MarketRadarErrorDescription.message(error, provider: "Candle listing")
                    AppDiagnostics.shared.record(.warning, "RadarChart", "ls-candle-resolution-failed",
                                                 "instrument=\(symbol) error=\(String(describing: error))")
                }
            }
        }
    }

    private func candles(symbol: String, signal: ScanResult?) -> some View {
        RadarChartPreview(symbol: symbol, companyName: companyName, companyMetadata: companyMetadata,
            signal: signal, currencyRates: currencyRates, displayCurrency: displayCurrency,
            refreshID: refreshID, providersReady: providersReady, yahooEnabled: yahooEnabled,
            providerRevision: providerRevision)
    }
}

/// Animate presentation only. Keep the chart identity, data tasks and hit targets intact.
private struct RadarArrival: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settled = false
    let symbol: String

    func body(content: Content) -> some View {
        content
            .offset(y: reduceMotion || settled ? 0 : 5)
            .opacity(reduceMotion || settled ? 1 : 0.75)
            .task(id: symbol) {
                guard !reduceMotion else { settled = true; return }
                settled = false
                await Task.yield()
                guard !Task.isCancelled else { return }
                withAnimation(.spring(duration: 0.32, bounce: 0.14)) { settled = true }
            }
    }
}

extension View {
    func radarArrival(_ symbol: String) -> some View {
        modifier(RadarArrival(symbol: symbol))
    }
}
