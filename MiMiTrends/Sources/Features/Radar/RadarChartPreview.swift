import SwiftUI

struct RadarChartPreview: View {
    #if os(macOS)
    @ResourcePreferences private var resources
    #endif
    let symbol: String
    let companyName: String
    let companyMetadata: RadarCompanyMetadata?
    let signal: ScanResult?
    let currencyRates: DisplayCurrencyRates?
    let displayCurrency: String
    let refreshID: Int
    let providersReady: Bool
    let yahooEnabled: Bool
    let providerRevision: Int

    @Environment(\.scenePhase) private var scenePhase
    @State private var allBars: [MinuteBar] = []
    @State private var minuteProvider = "Saved"
    @State private var yahooMinutes: (symbol: String, date: Date, bars: [MinuteBar])?
    @State private var dailyProvider = ""
    @State private var dailyBars: [MinuteBar] = []
    @State private var dailySymbol = ""
    @State private var dailyLoadedAt: Date?
    @State private var dailyError: String?
    @State private var isLoadingDaily = false
    @State private var importedTrades: [BrokerTradePosition] = []
    @AppStorage("chart.range.v1") private var rangeRaw = RadarChartRange.oneDay.rawValue
    @State private var errorMessage: String?
    @State private var isLoading = false
    @State private var showingTrades = true
    @State private var showingSignalFocus = true

    private var chartData: RadarChartData {
        RadarChartData(
            allBars: convertedBars ?? [],
            range: range,
            nowEpochSeconds: Int64(Date().timeIntervalSince1970),
            focusEpochSeconds: range.usesDailyBars ? nil : chartSignal.map { $0.signalEpochMillis / 1_000 },
            showingFocus: showingSignalFocus
        )
    }

    private var chartSignal: ScanResult? { range == .trades ? nil : signal }

    private var chartSignalEntryPrice: Double? {
        guard let chartSignal else { return nil }
        let source = chartSignal.priceCurrency ?? MinuteBar.defaultCurrency(for: symbol)
        return source == displayCurrency
            ? chartSignal.signalPrice
            : currencyRates?.convert(chartSignal.signalPrice, from: source, to: displayCurrency)
    }

    private var chartEventBar: MinuteBar? {
        let event = chartSignal?.eventCandle ?? allBars.first(where: {
            $0.minuteEpochSeconds == (chartSignal?.signalEpochMillis ?? 0) / 1_000
        })
        guard let event else { return nil }
        if let converted = convertedBars?.first(where: { $0.minuteEpochSeconds == event.minuteEpochSeconds }) {
            return converted
        }
        return RadarChartCurrency.bars([event], to: displayCurrency, rates: currencyRates)?.first
    }

    private var convertedBars: [MinuteBar]? {
        let source = range.usesDailyBars ? (dailySymbol == symbol ? dailyBars : []) : allBars
        return RadarChartCurrency.bars(source, to: displayCurrency, rates: currencyRates)
    }

    private var range: RadarChartRange {
        RadarChartRange(rawValue: rangeRaw) ?? .oneDay
    }

    private var rangeSelection: Binding<RadarChartRange> {
        Binding(get: { range }, set: { rangeRaw = $0.rawValue })
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                #if os(macOS)
                VStack(spacing: 8) {
                    let chartHeight = max(0, geometry.size.height - resources.reservedHeight)
                    chartContent(availableHeight: chartHeight)
                        .frame(minHeight: chartHeight, alignment: .top)
                    if resources.visible { RadarResourceFooter(options: resources) }
                }
                .frame(width: max(0, geometry.size.width))
                #else
                chartContent(availableHeight: geometry.size.height)
                    .frame(width: max(0, geometry.size.width), alignment: .leading)
                #endif
            }
        }
        .trendsPanel()
        .task(id: "\(symbol)|\(refreshID)|\(importedTrades.count)|\(range.rawValue)|\(providersReady)|\(yahooEnabled)|\(providerRevision)|\(scenePhase)") {
            guard scenePhase == .active, !range.usesDailyBars else { return }
            if !providersReady {
                await loadBars()
                return
            }
            repeat {
                await loadBars()
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
            } while !Task.isCancelled
        }
        .task(id: "daily|\(symbol)|\(range.rawValue)|\(providersReady)|\(yahooEnabled)|\(providerRevision)|\(refreshID)|\(scenePhase)") {
            guard scenePhase == .active, range.usesDailyBars, providersReady else { return }
            repeat {
                await loadDailyBarsIfNeeded()
                do { try await Task.sleep(for: .seconds(15 * 60)) } catch { return }
            } while !Task.isCancelled
        }
        .task(id: "trades|\(symbol)|\(companyName)") { await loadImportedTrades() }
        .onChange(of: symbol) { _, _ in
            showingSignalFocus = true
            allBars = []
            minuteProvider = "Saved"
        }
    }

    private func chartContent(availableHeight: CGFloat) -> some View {
        let data = chartData
        let trades = chartTrades
        let hasChart = !data.bars.isEmpty && (range.usesDailyBars ? dailyError : errorMessage) == nil
        return VStack(alignment: .leading, spacing: 8) {
            RadarChartHeader(
                symbol: symbol, companyName: companyName, metadata: companyMetadata,
                signal: chartSignal,
                eventBar: chartEventBar,
                lastBar: data.bars.last, provider: chartProvider, rates: currencyRates,
                currency: displayCurrency,
                hasTrades: hasChart && !data.visibleTrades(trades).isEmpty,
                focusAvailable: hasChart && data.canFocus,
                showingTrades: $showingTrades, showingSignalFocus: $showingSignalFocus, range: rangeSelection
            )
            if (range.usesDailyBars ? isLoadingDaily : isLoading) && data.bars.isEmpty {
                ProgressView(range.usesDailyBars ? "Loading daily price history" : "Loading chart history")
                    .frame(maxWidth: .infinity, minHeight: 180)
            } else if let message = range.usesDailyBars ? dailyError : errorMessage {
                Text(message).foregroundStyle(.red)
                    .frame(maxWidth: .infinity, minHeight: 180)
            } else if convertedBars == nil {
                ContentUnavailableView("Exchange rate unavailable", systemImage: "eurosign.arrow.circlepath",
                                       description: Text("Waiting for ECB reference rates to show this chart in \(displayCurrency)."))
                    .frame(maxWidth: .infinity, minHeight: 180)
            } else if data.bars.isEmpty {
                ContentUnavailableView(
                    "No prices in \(range.title)",
                    systemImage: "chart.xyaxis.line",
                    description: Text(range == .trades
                                      ? "Recent minute history is unavailable for these imported trades."
                                      : range.usesDailyBars && !yahooEnabled
                                          ? "Enable Yahoo market data to load weekly and yearly price history."
                                          : range.usesDailyBars ? "No daily prices are available for this symbol and period."
                                      : "No minute candles are available in this period. Choose Latest to view older saved candles.")
                )
                .frame(maxWidth: .infinity, minHeight: 180)
            } else {
                RadarChartPlot(
                    data: data, symbol: symbol,
                    displayCurrency: displayCurrency,
                    signal: chartSignal,
                    signalEntryPrice: chartSignalEntryPrice,
                    trades: showingTrades ? trades : [],
                    priceHeight: max(140, availableHeight - 180),
                    volumeHeight: 60
                )
                .id(displayCurrency)
                .radarArrival(symbol)
                .zIndex(10)
                if let last = data.bars.last {
                    Text("\(data.bars.count) \(range.usesDailyBars ? "\(dailyProvider) daily" : "\(minuteProvider) minute") bars · latest \(Date(timeIntervalSince1970: TimeInterval(last.minuteEpochSeconds)).formatted(.dateTime.month().day().hour().minute())) · chart in \(chartCurrency) · trading time · closed sessions compressed")
                        .font(.subheadline.weight(.light))
                        .foregroundStyle(TrendsColors.supportingInk)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var tradeHistoryBounds: ClosedRange<Int64>? {
        guard let first = importedTrades.map(\.entryEpochSeconds).min() else { return nil }
        let now = Int64(Date().timeIntervalSince1970)
        let last = importedTrades.map { $0.exitEpochSeconds ?? now }.max() ?? now
        let lower = max(first - 1_800, now - 6 * 86_400)
        let upper = min(last + 1_800, now)
        return lower <= upper ? lower...upper : nil
    }

    private var chartTrades: [BrokerTradePosition] {
        importedTrades.compactMap { RadarChartCurrency.trade($0, to: displayCurrency, rates: currencyRates) }
    }

    private var chartCurrency: String {
        displayCurrency
    }

    private var chartProvider: String {
        range.usesDailyBars ? (dailyProvider.isEmpty ? "Saved" : dailyProvider) : minuteProvider
    }

    private func loadBars() async {
        let requestedSymbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !requestedSymbol.isEmpty else {
            allBars = []
            return
        }
        if range == .trades && tradeHistoryBounds == nil { allBars = []; return }
        isLoading = true
        defer { isLoading = false }
        errorMessage = nil
        do {
            let now = Int64(Date().timeIntervalSince1970)
            let historyBounds = range == .trades ? tradeHistoryBounds : nil
            let loaded = try await Task.detached(priority: .userInitiated) {
                let store = try MarketBarStore(url: MarketBarStore.defaultURL())
                return try await store.loadRecentMinuteBars(
                    symbol: requestedSymbol,
                    fromEpochSeconds: historyBounds?.lowerBound ?? 0,
                    throughEpochSeconds: historyBounds?.upperBound ?? now,
                    limit: 2_000
                )
            }.value
            guard !Task.isCancelled else { return }
            var visibleBars = loaded
            var provider = "Saved"
            if providersReady, yahooEnabled, range != .trades,
               RadarChartHistory.needsHistory(loaded, range: range, nowEpochSeconds: now) {
                let fallback = await yahooMinuteHistory(symbol: requestedSymbol)
                guard !Task.isCancelled else { return }
                if !fallback.isEmpty {
                    let merged = RadarChartHistory.merged(saved: loaded, historical: fallback)
                    visibleBars = merged
                    if merged.count > loaded.count {
                        provider = loaded.isEmpty ? "Yahoo historical" : "Saved + Yahoo historical"
                    }
                }
            }
            allBars = visibleBars
            minuteProvider = provider
        } catch {
            guard !Task.isCancelled else { return }
            allBars = []
            errorMessage = error.localizedDescription
            AppDiagnostics.shared.record(
                .error, "RadarChart", "bars-load-failed",
                "symbol=\(requestedSymbol) error=\(String(describing: type(of: error)))"
            )
        }
    }

    private func hasBarsInRange(_ bars: [MinuteBar]) -> Bool {
        guard let latest = bars.last else { return false }
        guard let seconds = range.seconds else { return true }
        return latest.minuteEpochSeconds >= Int64(Date().timeIntervalSince1970) - seconds
    }

    private func yahooMinuteHistory(symbol: String) async -> [MinuteBar] {
        // Saved candles refresh every 30 seconds; avoid spending Yahoo quota on the same history every minute.
        if let cache = yahooMinutes, cache.symbol == symbol, Date().timeIntervalSince(cache.date) < 300 {
            return cache.bars
        }
        do {
            let bars = try await YahooRadarSource().minuteBars(symbol: symbol, includeExtendedHours: true)
            guard !Task.isCancelled else { return [] }
            yahooMinutes = (symbol, Date(), bars)
            return bars
        } catch {
            guard !Task.isCancelled else { return [] }
            yahooMinutes = (symbol, Date(), [])
            AppDiagnostics.shared.record(.warning, "RadarChart", "yahoo-history-unavailable",
                "symbol=\(symbol) error=\(String(describing: type(of: error)))")
            return []
        }
    }

    private func loadDailyBarsIfNeeded() async {
        guard range.usesDailyBars else { return }
        let requestedSymbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !requestedSymbol.isEmpty else { return }
        if yahooEnabled, dailySymbol == requestedSymbol, hasBarsInRange(dailyBars),
           let dailyLoadedAt,
           Date().timeIntervalSince(dailyLoadedAt) < 15 * 60 { return }
        isLoadingDaily = true
        defer { isLoadingDaily = false }
        dailyError = nil
        guard yahooEnabled else {
            dailyBars = []
            dailySymbol = requestedSymbol
            dailyProvider = ""
            dailyLoadedAt = nil
            return
        }
        do {
            let bars = try await YahooRadarSource().dailyBars(symbol: requestedSymbol)
            guard !Task.isCancelled else { return }
            dailyBars = bars
            dailyProvider = "Yahoo historical"
            dailySymbol = requestedSymbol
            dailyLoadedAt = .now
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            dailyBars = []
            dailyError = error.localizedDescription
            AppDiagnostics.shared.record(.warning, "RadarChart", "daily-history-failed",
                                         "symbol=\(requestedSymbol) error=\(String(describing: type(of: error)))")
        }
    }

    private func loadImportedTrades() async {
        let requestedSymbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !requestedSymbol.isEmpty else {
            importedTrades = []
            return
        }
        do {
            let requestedName = companyName
            let positions = try await Task.detached(priority: .utility) {
                let store = try BrokerTransactionStore(url: BrokerTransactionStore.defaultURL())
                let executions = try await store.loadExecutedTransactions()
                return BrokerTradeChartMatcher.positions(
                    symbol: requestedSymbol, companyName: requestedName, executions: executions
                )
            }.value
            guard !Task.isCancelled else { return }
            importedTrades = positions
        } catch {
            guard !Task.isCancelled else { return }
            importedTrades = []
            AppDiagnostics.shared.record(
                .warning, "RadarChart", "trades-load-failed",
                "symbol=\(requestedSymbol) error=\(String(describing: type(of: error)))"
            )
        }
    }
}
