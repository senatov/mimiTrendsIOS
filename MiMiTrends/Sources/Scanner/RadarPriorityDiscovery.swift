import Foundation

extension MarketRadarScanner {
    static func candleBatch(_ symbols: [String], processed: Set<String>, prioritySymbol: String?,
                            retainedSymbols: [String] = [], discoveryPriority: [String] = [],
                            urgentSymbols: [String] = [], lastScannedAt: [String: Date], now: Date) -> [String] {
        let selected = prioritySymbol?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let available = Set(symbols)
        func byLastCheck(_ first: String, _ second: String) -> Bool {
            (lastScannedAt[first] ?? .distantPast) < (lastScannedAt[second] ?? .distantPast)
        }
        let preferred = (urgentSymbols.sorted(by: byLastCheck) + [selected].compactMap { $0 }
            + retainedSymbols.sorted(by: byLastCheck)
            + discoveryPriority.sorted(by: byLastCheck) + symbols.prefix(3))
            .filter { available.contains($0) }
        var seen = Set<String>()
        let due = preferred.filter { seen.insert($0).inserted }
            .filter { now.timeIntervalSince(lastScannedAt[$0] ?? .distantPast) >= 60 }
        let pending = symbols.filter { !processed.contains($0) }
        let repeatBudget = min(8, max(4, 16 - pending.count))
        let repeats = Set(due.filter { processed.contains($0) }.prefix(repeatBudget))
        let priority = Array(due.filter { !processed.contains($0) || repeats.contains($0) }.prefix(8))
        let prioritized = Set(priority)
        return priority + pending.filter { !prioritized.contains($0) }.prefix(16 - priority.count)
    }

    static func recoverMissingISINs(
        _ candidates: [RadarCompanyCandidate], from known: [RadarCompanyCandidate]
    ) -> [RadarCompanyCandidate] {
        let identities = knownInstrumentISINs(candidates + known)
        return candidates.map { candidate in
            guard candidate.isin == nil, let isin = identities[candidate.symbol] else { return candidate }
            return RadarCompanyCandidate(symbol: candidate.symbol, name: candidate.name, isin: isin)
        }
    }

    static func knownInstrumentISINs(_ companies: [RadarCompanyCandidate]) -> [String: String] {
        let identities = companies.compactMap { company in
            company.isin.map { (symbol: company.symbol, isin: $0) }
        }
        return Dictionary(grouping: identities, by: \.symbol).compactMapValues { matches in
            guard let isin = matches.first?.isin, matches.allSatisfy({ $0.isin == isin }) else { return nil }
            return isin
        }
    }

    func refreshDrops(_ sessions: RadarTradingSessions) async {
        let source = TradingViewVolatilitySource()
        let startedAt = Date()
        nextDropRefreshAt = startedAt.addingTimeInterval(60)
        async let us = sessions.us == .regular ? Self.loadDrops(source, market: .unitedStates)
            : sessions.us == .preMarket ? Self.loadPreMarket(source) : []
        async let de = sessions.german == .regular ? Self.loadDrops(source, market: .germany) : []
        let (usResult, germanResult) = await (us, de)
        guard !Task.isCancelled else { return }
        let now = Date()
        let usCandidates = usDropSnapshot.update(usResult,
            sessionStart: RadarTradingMarket.unitedStates.sessionStart(at: startedAt), now: now)
        let germanCandidates = germanDropSnapshot.update(germanResult,
            sessionStart: RadarTradingMarket.germany.sessionStart(at: startedAt), now: now)
        dropCandidates = Self.orderedDropCandidates(usCandidates, germanCandidates, usPhase: sessions.us)
    }

    static func orderedDropCandidates(
        _ usCandidates: [TradingViewVolatilityCandidate],
        _ germanCandidates: [TradingViewVolatilityCandidate],
        usPhase: RadarTradingPhase
    ) -> [RadarCompanyCandidate] {
        if usPhase == .preMarket {
            // US candidates are ranked by turnover and German drops by percent.
            // Alternate the two lists so both markets reach the priority queue.
            let companies = (usCandidates + germanCandidates).map(\.company)
            let bySymbol = Dictionary(companies.map { ($0.symbol, $0) }, uniquingKeysWith: { first, _ in first })
            let order = Self.interleave(usCandidates.map(\.company.symbol), germanCandidates.map(\.company.symbol),
                                        limit: companies.count)
            return order.compactMap { bySymbol[$0] }
        }
        var seen = Set<String>()
        return (usCandidates + germanCandidates).sorted {
            $0.score == $1.score ? $0.company.symbol < $1.company.symbol : $0.score > $1.score
        }.map(\.company).filter { seen.insert($0.symbol).inserted }
    }

    private static func loadPreMarket(_ source: TradingViewVolatilitySource) async -> [TradingViewVolatilityCandidate]? {
        do {
            let candidates = try await source.loadPreMarket()
            AppDiagnostics.shared.record(.info, "TradingView", "premarket-candidates-loaded",
                                         "selected=\(candidates.count)")
            return candidates
        } catch {
            if !Task.isCancelled {
                AppDiagnostics.shared.record(.warning, "TradingView", "premarket-candidate-refresh-failed",
                                             "error=\(String(describing: error))")
            }
            return nil
        }
    }

    private static func loadDrops(_ source: TradingViewVolatilitySource,
                                  market: TradingViewVolatilitySource.Market) async -> [TradingViewVolatilityCandidate]? {
        do {
            let candidates = try await source.loadShortDrops(market)
            AppDiagnostics.shared.record(.info, "TradingView", "short-drop-candidates-loaded",
                "market=\(market) selected=\(candidates.count)")
            return candidates
        } catch {
            if !Task.isCancelled {
                AppDiagnostics.shared.record(.warning, "TradingView", "short-drop-refresh-failed",
                    "market=\(market) error=\(String(describing: error))")
            }
            return nil
        }
    }

    func loadWatchlist() async -> [String] {
        do {
            if watchlistStore == nil {
                watchlistStore = try WatchlistStore(url: WatchlistStore.defaultURL())
            }
            return try await watchlistStore?.load().map(\.symbol) ?? []
        } catch {
            AppDiagnostics.shared.record(.warning, "Radar", "watchlist-load-failed",
                "error=\(String(describing: error))")
            return []
        }
    }

    /// Full-directory EIX support for insider rows; unlike verifiedEIXSymbols this is not pool-scoped.
    func eixSupportedSymbols() async -> Set<String> {
        await TradeHistoryWatchlist.shared.ensureListingDirectory()
        let directory = await TradeHistoryWatchlist.shared.listingSymbolISINs()
        let availableISINs = availableEIXISINs()
        let supported = RadarInsiderEIXFilter.supportedSymbols(
            symbolISINs: directory, availableISINs: availableISINs)
        if supported.isEmpty || directory.isEmpty || availableISINs.isEmpty {
            AppDiagnostics.shared.record(.warning, "Radar", "insider-eix-filter-unavailable",
                "directory=\(directory.count) eix=\(availableISINs.count) supported=\(supported.count)")
        }
        return supported
    }

    func loadRecentPurchases(candidates: [RadarCompanyCandidate],
                             useTradingView: Bool) async -> TradeHistoryWatchlist.Snapshot {
        do {
            return try await TradeHistoryWatchlist.shared.load(candidates: candidates, useTradingView: useTradingView)
        }
        catch {
            AppDiagnostics.shared.record(.warning, "Radar", "trade-history-watchlist-load-failed",
                                         "error=\(String(describing: error))")
            return TradeHistoryWatchlist.Snapshot(entries: [], fcfYields: [:])
        }
    }

    func logPriority(watchlist: [String], pool: [String], drops: [RadarCompanyCandidate],
                     verified: Set<String>) {
        let watched = Set(watchlist)
        let included = Set(pool)
        let candidates = watched.union(drops.map(\.symbol))
        var reported: [String: String] = [:]
        for symbol in candidates.sorted() {
            let source = watched.contains(symbol) ? "watchlist" : "short-drop"
            let eix = verified.contains(symbol) ? "verified" : "unverified"
            let status = "source=\(source) screenerEIX=\(eix) inPool=\(included.contains(symbol))"
            reported[symbol] = status
            if reportedPriority[symbol] != status {
                AppDiagnostics.shared.record(.info, "Radar", "priority-candidate",
                    "symbol=\(symbol) \(status)")
            }
        }
        reportedPriority = reported
    }
}


struct RadarDropSnapshot {
    private var candidates: [TradingViewVolatilityCandidate] = []
    private var sessionStart: Date?
    private var loadedAt: Date?

    mutating func update(_ result: [TradingViewVolatilityCandidate]?,
                         sessionStart: Date?, now: Date) -> [TradingViewVolatilityCandidate] {
        if let result {
            candidates = result
            self.sessionStart = sessionStart
            loadedAt = now
        } else if sessionStart != self.sessionStart
            || loadedAt.map({ now.timeIntervalSince($0) >= 180 }) != false {
            self = RadarDropSnapshot()
        }
        return candidates
    }
}

struct RadarQueueTiming {
    private var members = Set<String>()
    private var enteredAt: [String: Date] = [:]

    mutating func update(symbols: [String], now: Date) {
        let current = Set(symbols)
        enteredAt = enteredAt.filter { current.contains($0.key) }
        for symbol in current.subtracting(members) { enteredAt[symbol] = now }
        members = current
    }

    mutating func recordFirstChecks(
        _ symbols: [String], urgent: Set<String>, preferred: Set<String>, now: Date
    ) {
        var delays: [String: [Int]] = [:]
        for symbol in symbols {
            guard let entered = enteredAt.removeValue(forKey: symbol) else { continue }
            let source = urgent.contains(symbol) ? "drop" : preferred.contains(symbol) ? "preferred" : "discovery"
            delays[source, default: []].append(Int(max(0, now.timeIntervalSince(entered)) * 1_000))
        }
        for (source, samples) in delays.sorted(by: { $0.key < $1.key }) {
            AppDiagnostics.shared.record(.info, "Radar", "candidate-first-check",
                "source=\(source) count=\(samples.count) waitMinMs=\(samples.min() ?? 0) waitMaxMs=\(samples.max() ?? 0)")
        }
    }
}
