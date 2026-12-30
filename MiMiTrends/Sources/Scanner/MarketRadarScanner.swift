import Foundation

actor MarketRadarScanner {
    private let yahoo = YahooRadarSource()
    private let tradingView = TradingViewVolatilitySource()
    private let eix = EIXInstrumentSource()
    private var candidateStore: RadarCandidateStore?
    private var germanCandidates: [RadarCompanyCandidate] = []
    private var usCandidates: [RadarCompanyCandidate] = []
    private var activeGermanCandidates: [RadarCompanyCandidate] = []
    private var activeUSCandidates: [RadarCompanyCandidate] = []
    private var strongGermanCandidates: [RadarCompanyCandidate] = []
    private var strongUSCandidates: [RadarCompanyCandidate] = []
    var watchlistStore: WatchlistStore?
    var dropCandidates: [RadarCompanyCandidate] = []
    var nextDropRefreshAt = Date.distantPast
    var usDropSnapshot = RadarDropSnapshot()
    var germanDropSnapshot = RadarDropSnapshot()
    var reportedPriority: [String: String] = [:]
    private var eixISINs: Set<String> = []
    private var nextSample = ContinuousClock.now
    private var nextEIXRefreshAt: Date = .distantPast
    private var previousSessions: RadarTradingSessions?
    private var previousEnabledProviders: Set<MarketProvider>?
    private var endpointSignature = ""
    private var nextDiscoveryAt: Date = .distantPast
    private var tradingViewTotals = RadarSourceTotals()
    private var candleStore: MarketBarStore?
    private var candleOutcomes: [String: SymbolOutcome] = [:]
    private var candleCooldownUntil: Date?
    private var candleScanRound = 0
    private var nextScanRoundAt: Date = .distantPast
    private var lastCandleScanAt: [String: Date] = [:]
    private var queueTiming = RadarQueueTiming()

    func scan(enabledProviders: Set<MarketProvider> = Set(MarketProvider.allCases),
              retainedSymbols: [String] = []) async throws -> MarketRadarCycle {
        try Task.checkCancellation()
        let start = ContinuousClock.now
        defer {
            let elapsed = start.duration(to: .now)
            let slow = elapsed >= .seconds(3)
            if slow || .now >= nextSample {
                if .now >= nextSample { nextSample = .now + .seconds(300) }
                AppDiagnostics.shared.record(slow ? .warning : .info, "Radar", "candidate-scan",
                    "elapsedMs=\(AppDiagnostics.milliseconds(elapsed)) footprintMiB=\(AppDiagnostics.footprintMiB()) cachedISINs=\(eixISINs.count) cancelled=\(Task.isCancelled)")
            }
        }
        let sessions = RadarTradingSessions(at: Date())
        let firstScan = candidateStore == nil
        if firstScan {
            candidateStore = try? RadarCandidateStore(directory: RadarCandidateStore.defaultDirectory())
        }
        if let candidateStore {
            await pruneCandidateCache(candidateStore)
            if firstScan {
                germanCandidates = (try? await candidateStore.candidateSnapshot(source: "tradingViewDELargeCap")) ?? []
                usCandidates = (try? await candidateStore.candidateSnapshot(source: "tradingViewUSLargeCap")) ?? []
                activeGermanCandidates = (try? await candidateStore.candidateSnapshot(source: "tradingViewActiveDELargeCap")) ?? []
                activeUSCandidates = (try? await candidateStore.candidateSnapshot(source: "tradingViewActiveUSLargeCap")) ?? []
                strongGermanCandidates = (try? await candidateStore.candidateSnapshot(source: "tradingViewStrongDELargeCap")) ?? []
                strongUSCandidates = (try? await candidateStore.candidateSnapshot(source: "tradingViewStrongUSLargeCap")) ?? []
                eixISINs = (try? await candidateStore.eixSnapshot()) ?? []
            }
        }
        if Date() >= nextEIXRefreshAt, EIXInstrumentSource.shouldRefresh(at: Date(), cachedCount: eixISINs.count) {
            // EIX pretrade files are published once daily. Refresh at most every 6 hours on weekdays.
            nextEIXRefreshAt = Date().addingTimeInterval(6 * 60 * 60)
            do {
                eixISINs = try await eix.load()
                try? await candidateStore?.saveEIXSnapshot(eixISINs)
                AppDiagnostics.shared.record(.info, "EIX", "instruments-loaded",
                                             "isins=\(eixISINs.count)")
            } catch {
                nextEIXRefreshAt = Date().addingTimeInterval(5 * 60)
                AppDiagnostics.shared.record(.warning, "EIX", "instrument-refresh-failed",
                                             "error=\(String(reflecting: error)) cachedISINs=\(eixISINs.count)")
            }
        }
        let urls = ProviderEndpointStore.url(for: .tradingViewGermany).absoluteString + "|" +
            ProviderEndpointStore.url(for: .tradingViewUS).absoluteString
        if previousEnabledProviders != enabledProviders || endpointSignature != urls {
            previousEnabledProviders = enabledProviders
            endpointSignature = urls
            nextDiscoveryAt = .distantPast
            nextDropRefreshAt = .distantPast
            usDropSnapshot = RadarDropSnapshot()
            germanDropSnapshot = RadarDropSnapshot()
        }
        if enabledProviders.contains(.tradingView),
           Date() >= nextDiscoveryAt || sessions != previousSessions {
            await refreshCandidates(sessions: sessions)
        }
        if enabledProviders.contains(.tradingView), enabledProviders.contains(.yahoo),
           Date() >= nextDropRefreshAt || sessions != previousSessions {
            await refreshDrops(sessions)
        }
        let watched = enabledProviders.contains(.yahoo) ? await loadWatchlist() : []
        let purchases = enabledProviders.contains(.yahoo)
            ? await loadRecentPurchases(candidates: discoveredCompanies, useTradingView: enabledProviders.contains(.tradingView))
            : TradeHistoryWatchlist.Snapshot(entries: [], fcfYields: [:])
        let unavailable = await YahooSymbolResolutionStore.shared.skippedSymbols()
        previousSessions = sessions
        return candidateCycle(sessions: sessions, enabledProviders: enabledProviders,
                              retainedSymbols: retainedSymbols, watchlist: watched, purchases: purchases, unavailable: unavailable)
    }

    private func pruneCandidateCache(_ store: RadarCandidateStore) async {
        do {
            let removed = try await store.pruneExpiredSnapshots()
            if removed > 0 {
                AppDiagnostics.shared.record(.info, "Radar", "expired-candidate-snapshots-removed",
                                             "count=\(removed)")
            }
        } catch {
            AppDiagnostics.shared.record(.warning, "Radar", "candidate-cache-cleanup-failed",
                                         "error=\(String(reflecting: error))")
        }
    }

    private func refreshCandidates(sessions: RadarTradingSessions) async {
        nextDiscoveryAt = Date().addingTimeInterval(10 * 60)
        var failed = false
        for market in [TradingViewVolatilitySource.Market.germany, .unitedStates] {
            let active = market == .germany ? sessions.german == .regular : sessions.us.isTrading
            guard active else { continue }
            let activeKey = market == .germany ? "tradingViewActiveDELargeCap" : "tradingViewActiveUSLargeCap"
            let strongKey = market == .germany ? "tradingViewStrongDELargeCap" : "tradingViewStrongUSLargeCap"
            tradingViewTotals.operations += 1
            do {
                let loaded = try await tradingView.loadActive(market)
                let companies = loaded.map(\.company)
                if market == .germany { activeGermanCandidates = companies }
                else { activeUSCandidates = companies }
                tradingViewTotals.received += loaded.count
                tradingViewTotals.valid += loaded.count
                try? await candidateStore?.saveCandidateSnapshot(companies, source: activeKey)
                AppDiagnostics.shared.record(.info, "TradingView", "active-candidates-loaded",
                    "market=\(activeKey) selected=\(loaded.count) refreshMinutes=10")
            } catch {
                if Task.isCancelled { return }
                failed = true
                tradingViewTotals.errors += 1
                tradingViewTotals.lastErrorMessage =
                    MarketRadarErrorDescription.message(error, provider: "TradingView")
                AppDiagnostics.shared.record(.warning, "TradingView", "active-candidate-refresh-failed",
                    "market=\(market) error=\(String(describing: type(of: error)))")
            }
            let marketClock: RadarTradingMarket = market == .germany ? .germany : .unitedStates
            if Self.canScanStrongRisers(market: marketClock, at: Date()) {
                tradingViewTotals.operations += 1
                do {
                    let loaded = try await tradingView.loadStrongRisers(market)
                    let companies = loaded.map(\.company)
                    if market == .germany { strongGermanCandidates = companies }
                    else { strongUSCandidates = companies }
                    tradingViewTotals.received += loaded.count
                    tradingViewTotals.valid += loaded.count
                    try? await candidateStore?.saveCandidateSnapshot(companies, source: strongKey)
                    AppDiagnostics.shared.record(.info, "TradingView", "strong-risers-loaded",
                        "market=\(strongKey) selected=\(loaded.count) refreshMinutes=10")
                } catch {
                    if Task.isCancelled { return }
                    tradingViewTotals.errors += 1
                    AppDiagnostics.shared.record(.warning, "TradingView", "strong-risers-refresh-failed",
                        "market=\(strongKey) error=\(String(describing: type(of: error)))")
                }
            }
            tradingViewTotals.operations += 1
            do {
                let loaded = try await tradingView.load(market)
                let companies = Self.recoverMissingISINs(loaded.map(\.company), from: discoveredCompanies)
                if market == .germany { germanCandidates = companies }
                else { usCandidates = companies }
                tradingViewTotals.received += loaded.count
                tradingViewTotals.valid += loaded.count
                let key = market == .germany ? "tradingViewDELargeCap" : "tradingViewUSLargeCap"
                try? await candidateStore?.saveCandidateSnapshot(companies, source: key)
                AppDiagnostics.shared.record(.info, "TradingView", "candidates-loaded",
                    "market=\(key) selected=\(loaded.count) refreshMinutes=10")
            } catch {
                if Task.isCancelled { return }
                failed = true
                tradingViewTotals.errors += 1
                tradingViewTotals.lastErrorMessage =
                    MarketRadarErrorDescription.message(error, provider: "TradingView")
                AppDiagnostics.shared.record(.warning, "TradingView", "candidate-refresh-failed",
                    "market=\(market) error=\(String(describing: type(of: error)))")
            }
        }
        if failed {
            MarketProviderAccess.setHealth("Needs attention", for: .tradingView,
                detail: tradingViewTotals.lastErrorMessage)
            nextDiscoveryAt = Date().addingTimeInterval(60)
        } else {
            tradingViewTotals.lastErrorMessage = nil
            if MarketProviderAccess.health(.tradingView) != "Connected" {
                MarketProviderAccess.setHealth("Connected", for: .tradingView)
            }
        }
    }

    private func candidateCycle(sessions: RadarTradingSessions,
                                enabledProviders: Set<MarketProvider>,
                                retainedSymbols: [String], watchlist: [String],
                                purchases: TradeHistoryWatchlist.Snapshot, unavailable: Set<String>) -> MarketRadarCycle {
        let enabled = enabledProviders.contains(.tradingView) && enabledProviders.contains(.yahoo)
        let eligibleUS = Self.eixCandidates(usCandidates, availableISINs: eixISINs)
        let eligibleGerman = Self.eixCandidates(germanCandidates, availableISINs: eixISINs)
        let activeUS = Self.eixCandidates(activeUSCandidates, availableISINs: eixISINs)
        let activeGerman = Self.eixCandidates(activeGermanCandidates, availableISINs: eixISINs)
        let now = Date()
        let strongUS = Self.canScanStrongRisers(market: .unitedStates, at: now)
            ? Self.eixCandidates(strongUSCandidates, availableISINs: eixISINs) : []
        let strongGerman = Self.canScanStrongRisers(market: .germany, at: now)
            ? Self.eixCandidates(strongGermanCandidates, availableISINs: eixISINs) : []
        let ranked = enabled ? RadarScanPool.prioritizedSymbols(
            activeUS: activeUS.map(\.symbol), activeGerman: activeGerman.map(\.symbol),
            strongUS: strongUS.map(\.symbol), strongGerman: strongGerman.map(\.symbol),
            volatileUS: eligibleUS.map(\.symbol), volatileGerman: eligibleGerman.map(\.symbol),
            germanOpen: sessions.german == .regular, usOpen: sessions.us.isTrading,
            fcfYields: purchases.fcfYields, excluded: unavailable, candidateLimit: Int.max
        ) : []
        func isOpen(_ symbol: String) -> Bool {
            !unavailable.contains(symbol) && MarketCandidateFilter.supportsYahooBars(symbol: symbol) &&
                (MarketCandidateFilter.isGermanSymbol(symbol)
                    ? sessions.german == .regular : sessions.us.isTrading)
        }
        let bought = purchases.entries.compactMap(\.radarSymbol)
        let priority = purchases.entries.filter(\.isPriority).compactMap(\.radarSymbol).filter(isOpen)
        let retained = retainedSymbols.filter(isOpen)
        let drops = enabled ? Self.eixCandidates(dropCandidates, availableISINs: eixISINs)
            .map(\.symbol).filter(isOpen) : []
        let watched = bought.filter(isOpen).appendingUnique(watchlist.filter(isOpen))
        let allCandidates = discoveredCompanies
        let instrumentISINs = Self.knownInstrumentISINs(allCandidates)
        let urgent = Array(RadarScanPool.distinctListings(drops, instrumentISINs: instrumentISINs)
            .prefix(RadarScanPool.maximumShortDrops))
        let pool = RadarScanPool.withRetainedSymbols(enabled ? retained : [], ranked: ranked,
                                                     watchlist: watched, drops: urgent, instrumentISINs: instrumentISINs)
        logPriority(watchlist: bought.appendingUnique(watchlist), pool: pool, drops: enabled ? dropCandidates : [],
                    verified: verifiedEIXSymbols())

        let names = Dictionary(purchases.entries.compactMap { entry in entry.radarSymbol.map { ($0, entry.name) } }
            + allCandidates.map { ($0.symbol, $0.name) },
                               uniquingKeysWith: { first, _ in first })
        return MarketRadarCycle(
            yahoo: RadarSourceTotals(), tradingView: tradingViewTotals,
            yahooCooldownUntil: candleCooldownUntil, initialScanProcessed: 0, initialScanTotal: 0,
            scannedSymbols: 0, companyNames: names,
            progress: MarketScanProgress(processed: 0, total: 0, successful: 0, skipped: 0,
                noRecentBars: 0, noReportedVolume: 0, unsupported: 0, errors: 0,
                issues: [tradingViewTotals.lastErrorMessage].compactMap { $0 },
                activeSymbols: [], lastUpdatedAt: nil),
            candidates: pool.map { RadarCompanyCandidate(symbol: $0, name: names[$0] ?? $0, isin: instrumentISINs[$0]) },
            prioritySymbols: priority.appendingUnique(watchlist).filter { pool.contains($0) },
            purchaseSymbols: Set(bought), instrumentISINs: instrumentISINs, urgentSymbols: urgent
        )
    }

    static func eixCandidates(_ candidates: [RadarCompanyCandidate],
                              availableISINs: Set<String>) -> [RadarCompanyCandidate] {
        candidates.filter { $0.isin.map(availableISINs.contains) ?? false }
    }

    static func canScanStrongRisers(market: RadarTradingMarket, at date: Date) -> Bool {
        if market.phase(at: date) == .afterHours { return true }
        guard market.phase(at: date) == .regular,
              let start = market.sessionStart(at: date) else { return false }
        return date.timeIntervalSince(start) >= 60 * 60
    }

    private var discoveredCompanies: [RadarCompanyCandidate] {
        dropCandidates + strongUSCandidates + strongGermanCandidates +
            activeUSCandidates + activeGermanCandidates + usCandidates + germanCandidates
    }

    func verifiedEIXSymbols() -> Set<String> {
        Set(Self.eixCandidates(discoveredCompanies, availableISINs: eixISINs).map(\.symbol))
    }

    func availableEIXISINs() -> Set<String> { eixISINs }

    static func interleave(_ first: [String], _ second: [String], limit: Int) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        for index in 0..<max(first.count, second.count) {
            if index < first.count, seen.insert(first[index]).inserted { result.append(first[index]) }
            if index < second.count, seen.insert(second[index]).inserted { result.append(second[index]) }
            if result.count >= limit { break }
        }
        return Array(result.prefix(max(0, limit)))
    }

    static func scanSlice(_ symbols: [String], offset: Int, limit: Int) -> [String] {
        guard !symbols.isEmpty, limit > 0 else { return [] }
        return (0..<min(limit, symbols.count)).map { symbols[(offset + $0) % symbols.count] }
    }

    static func scanBatch(_ symbols: [String], processed: Set<String>, offset: Int, limit: Int) -> [String] {
        let pending = symbols.filter { !processed.contains($0) }
        return pending.isEmpty ? scanSlice(symbols, offset: offset, limit: limit)
            : Array(pending.prefix(max(0, limit)))
    }

    func scanCandles(_ cycle: MarketRadarCycle, enabled: Bool,
                     prioritySymbol: String? = nil,
                     retainedSymbols: [String] = []) async -> (cycle: MarketRadarCycle, recordedSignal: Bool, recheckedSignal: Bool) {
        let batchStart = ContinuousClock.now
        let symbols = cycle.candidates.map(\.symbol)
        queueTiming.update(symbols: enabled ? symbols : [], now: Date())
        candleOutcomes = candleOutcomes.filter { symbols.contains($0.key) }
        lastCandleScanAt = lastCandleScanAt.filter { symbols.contains($0.key) }
        guard enabled, !symbols.isEmpty else { return (cycle, false, false) }
        if candleOutcomes.count == symbols.count && Date() >= nextScanRoundAt {
            candleOutcomes.removeAll()
            candleScanRound += 1
            nextScanRoundAt = .distantPast
        }
        if candleStore == nil {
            do { candleStore = try MarketBarStore(url: MarketBarStore.defaultURL()) }
            catch {
                AppDiagnostics.shared.record(.error, "Radar", "candle-store-unavailable",
                    "error=\(String(describing: error))")
            }
        }
        guard let candleStore else { return (cycle, false, false) }
        let skipped = await YahooSymbolResolutionStore.shared.skippedSymbols()
        let urgentSymbols = Set(cycle.urgentSymbols)
        let diagnosticsSymbols = Set(cycle.prioritySymbols).union(urgentSymbols)
        let batch = Self.candleBatch(symbols, processed: Set(candleOutcomes.keys),
                                     prioritySymbol: prioritySymbol, retainedSymbols: retainedSymbols,
                                     discoveryPriority: cycle.prioritySymbols, urgentSymbols: cycle.urgentSymbols,
                                     lastScannedAt: lastCandleScanAt, now: Date())
        let retained = Set(retainedSymbols)
        var recordedSignal = false
        var recheckedSignal = false
        if let cooldown = candleCooldownUntil, Date() >= cooldown { candleCooldownUntil = nil }
        if candleCooldownUntil == nil {
            let settings = RadarScanPreferencesStore.load()
            for start in stride(from: 0, to: batch.count, by: 4) {
                let chunk = Array(batch[start..<min(start + 4, batch.count)])
                queueTiming.recordFirstChecks(chunk.filter { !skipped.contains($0) },
                    urgent: urgentSymbols, preferred: diagnosticsSymbols, now: Date())
                let yahoo = self.yahoo
                let results = await withTaskGroup(of: SymbolOutcome.self, returning: [SymbolOutcome].self) { group in
                    for symbol in chunk {
                        group.addTask {
                            if skipped.contains(symbol) {
                                return SymbolOutcome(symbol: symbol, received: 0, failure: nil, skipped: true)
                            }
                            return await RadarCandleScan.load(symbol: symbol, yahoo: yahoo,
                                barStore: candleStore, settings: settings,
                                instrumentISIN: cycle.instrumentISINs[symbol],
                                logNoSignal: diagnosticsSymbols.contains(symbol))
                        }
                    }
                    var outcomes: [SymbolOutcome] = []
                    for await outcome in group { outcomes.append(outcome) }
                    return outcomes
                }
                for outcome in results {
                    candleOutcomes[outcome.symbol] = outcome
                    lastCandleScanAt[outcome.symbol] = Date()
                    recordedSignal = recordedSignal || outcome.recordedSignal
                    recheckedSignal = recheckedSignal || (outcome.usable && retained.contains(outcome.symbol))
                    if outcome.rateLimited {
                        candleCooldownUntil = Date().addingTimeInterval(30 * 60)
                    }
                }
                if candleCooldownUntil != nil { break }
            }
        }
        let values = Array(candleOutcomes.values)
        if values.count == symbols.count && nextScanRoundAt == .distantPast {
            nextScanRoundAt = Date().addingTimeInterval(120)
        }
        let successful = values.filter(\.usable).count
        if successful > 0, MarketProviderAccess.health(.yahoo) != "Connected" {
            MarketProviderAccess.setHealth("Connected", for: .yahoo)
        }
        let unsupported = values.filter { $0.rejectedSymbol != nil }.count
        let noRecent = values.filter { $0.skipped && $0.rejectedSymbol == nil && !$0.missingVolume }.count
        let noVolume = values.filter(\.missingVolume).count
        let errors = values.filter { $0.failure != nil }.count
        let issues = Array(Set(values.compactMap(\.failure))).sorted()
        let progress = MarketScanProgress(processed: values.count, total: symbols.count,
            successful: successful, skipped: values.filter(\.skipped).count,
            noRecentBars: noRecent, noReportedVolume: noVolume,
            unsupported: unsupported, errors: errors,
            issues: issues, activeSymbols: [], lastUpdatedAt: Date())
        AppDiagnostics.shared.record(.info, "Radar", "candle-scan-progress",
            "elapsedMs=\(AppDiagnostics.milliseconds(batchStart.duration(to: .now))) round=\(candleScanRound) checked=\(progress.processed)/\(progress.total) usable=\(successful) skipped=\(progress.skipped) noRecent=\(noRecent) noVolume=\(noVolume) unsupported=\(unsupported) errors=\(errors)")
        return (cycle.reporting(progress, cooldown: candleCooldownUntil ?? cycle.yahooCooldownUntil),
                recordedSignal, recheckedSignal)
    }
}
