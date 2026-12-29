import Foundation

struct LSCandidateStatus: Sendable {
    let quotes: [MarketPageQuote]
    let lastSuccessAtMillis: Int64?
    let lastAttemptSucceeded: Bool
    let requestCount: Int
    let errorCount: Int
    let quoteMoves: [ScanResult]

    func freshCount(atMillis now: Int64) -> Int {
        quotes.filter { now - $0.observedAtMillis >= -30_000 && now - $0.observedAtMillis <= 600_000 }.count
    }
}

actor LSCandidatePool {
    private let source: LangSchwarzQuoteSource
    private var quotes: [MarketPageQuote] = []
    private var lastStoredQuotes: [String: MarketPageQuote] = [:]
    private var lastSuccessAtMillis: Int64?
    private var lastAttemptSucceeded = false
    private var nextAttemptAtMillis: Int64 = 0
    private var requestCount = 0
    private var errorCount = 0
    private var quoteMoves: [ScanResult] = []

    init(source: LangSchwarzQuoteSource = LangSchwarzQuoteSource()) {
        self.source = source
    }

    func stop() -> LSCandidateStatus {
        lastAttemptSucceeded = false
        quoteMoves = []
        nextAttemptAtMillis = 0
        return status()
    }

    func refreshIfNeeded() async -> LSCandidateStatus {
        let now = Int64(Date().timeIntervalSince1970 * 1_000)
        guard now >= nextAttemptAtMillis else { return status() }
        requestCount += 1
        do {
            let loaded = try await source.loadQuotes()
            try Task.checkCancellation()
            await LSChartInstrumentResolver.shared.register(loaded)
            let store = try MarketQuoteStore(url: MarketQuoteStore.defaultURL())
            let storageTime = Int64(Date().timeIntervalSince1970 * 1_000)
            let changed = loaded.filter { quote in
                guard storageTime - quote.observedAtMillis <= 570_000 else { return false }
                guard let previous = lastStoredQuotes[quote.identifier] else { return true }
                let priceChange = abs(quote.midpointEUR / previous.midpointEUR - 1)
                return storageTime - previous.observedAtMillis >= 30_000 || priceChange >= 0.0001 ||
                    abs(quote.askEUR - quote.bidEUR - (previous.askEUR - previous.bidEUR)) >= 0.0001
            }
            _ = try await store.record(changed.map(MarketQuoteRecord.init), nowMillis: storageTime)
            for quote in changed { lastStoredQuotes[quote.identifier] = quote }

            // Feed real-time L&S mid-quotes into the minute-bar builder for
            // listings whose Yahoo symbol mapping is already known. Completed
            // bars are persisted so the candle scanner sees real-time German data.
            await feedMinuteBarBuilder(loaded, nowMillis: storageTime)
            let eurIDs = Set(loaded.filter { $0.sourceCurrency == "EUR" }.map(\.identifier))
            let observations = try await store.loadLS(sinceMillis: storageTime - 31 * 60_000)
            let grouped = Dictionary(grouping: observations.filter { eurIDs.contains($0.instrumentID) }, by: \.instrumentID)
            let settings = RadarScanPreferencesStore.load()
            let shortMoves = grouped.values.compactMap {
                LSQuoteMoveDetector.detect($0, nowMillis: storageTime, settings: settings)
            }.sorted { abs($0.windowChangePercent) > abs($1.windowChangePercent) }
            quoteMoves = shortMoves
            AppDiagnostics.shared.record(.info, "LangSchwarz", "quote-history-updated",
                                         "quotes=\(loaded.count) storedSamples=\(changed.count) shortMoves=\(shortMoves.count)")
            quotes = loaded
            let completed = Int64(Date().timeIntervalSince1970 * 1_000)
            lastSuccessAtMillis = completed
            lastAttemptSucceeded = true
            nextAttemptAtMillis = completed + 30_000
            AppDiagnostics.shared.record(.info, "LangSchwarz", "refresh-success",
                                         "quotes=\(loaded.count)")
        } catch LangSchwarzQuoteError.noFreshQuotes {
            if Task.isCancelled { return status() }
            lastAttemptSucceeded = false
            quoteMoves = []
            let nowDate = Date()
            let quoteSessionOpen = LangSchwarzMarketSession.isQuoteVenueOpen(at: nowDate)
            let retryMillis: Int64 = quoteSessionOpen ? 60_000 : 300_000
            nextAttemptAtMillis = now + retryMillis
            AppDiagnostics.shared.record(.info, "LangSchwarz", "refresh-no-fresh-quotes",
                "lsQuoteSession=\(quoteSessionOpen ? "open" : "closed") underlyingOpen=\(LangSchwarzMarketSession.underlyingOpenEndpoints(at: nowDate).map(\.rawValue).joined(separator: ",")) retrySeconds=\(retryMillis / 1_000) errorsUnchanged=true")
        } catch {
            if Task.isCancelled || error is CancellationError { return status() }
            lastAttemptSucceeded = false
            quoteMoves = []
            errorCount += 1
            nextAttemptAtMillis = now + 5 * 60_000
            AppDiagnostics.shared.record(.warning, "LangSchwarz", "refresh-failed",
                                         "error=\(String(describing: type(of: error)))")
        }
        return status()
    }

    /// Feeds EUR mid-quote samples to LSMinuteBarBuilder for quotes whose
    /// L&S path → Yahoo symbol mapping is already cached. Completed minute
    /// bars are written to MarketBarStore.
    private func feedMinuteBarBuilder(_ quotes: [MarketPageQuote], nowMillis: Int64) async {
        let builder = LSMinuteBarBuilder.shared
        var samples: [LSMinuteBarBuilder.Sample] = []
        for quote in quotes {
            guard quote.sourceCurrency == "EUR" else { continue }
            guard let yahooSymbol = await builder.yahooSymbol(forPath: quote.path) else { continue }
            samples.append(LSMinuteBarBuilder.Sample(
                yahooSymbol: yahooSymbol,
                midpointEUR: quote.midpointEUR,
                observedAtMillis: quote.observedAtMillis
            ))
        }
        guard !samples.isEmpty else { return }
        let completed = await builder.ingest(samples, nowMillis: nowMillis)
        guard !completed.isEmpty else { return }
        do {
            let barStore = try MarketBarStore(url: MarketBarStore.defaultURL())
            let written = try await barStore.upsertBatch(completed)
            if written > 0 {
                AppDiagnostics.shared.record(.info, "LangSchwarz", "minute-bars-written",
                    "bars=\(written) symbols=\(Set(completed.map(\.symbol)).count)")
            }
        } catch {
            AppDiagnostics.shared.record(.warning, "LangSchwarz", "minute-bar-write-failed",
                "error=\(String(describing: type(of: error)))")
        }
    }

    private func status() -> LSCandidateStatus {
        LSCandidateStatus(quotes: quotes, lastSuccessAtMillis: lastSuccessAtMillis,
                          lastAttemptSucceeded: lastAttemptSucceeded,
                          requestCount: requestCount, errorCount: errorCount, quoteMoves: quoteMoves)
    }
}
