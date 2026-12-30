import Foundation

struct TradeHistoryWatchEntry: Identifiable, Sendable {
    let id: String
    let name: String
    let symbol: String?
    let tradingDays: Int
    let latestTrade: Date
    let isPriority: Bool
    var fcfYield: Double? = nil

    var radarSymbol: String? {
        symbol.flatMap { MarketCandidateFilter.supportsYahooBars(symbol: $0) ? $0 : nil }
    }
}

actor TradeHistoryWatchlist {
    static let shared = TradeHistoryWatchlist()
    struct Snapshot: Sendable {
        let entries: [TradeHistoryWatchEntry]
        let fcfYields: [String: Double]
    }

    private var store: BrokerTransactionStore?
    private var symbols: [String: String] = [:]
    private var germanDirectory = TradingViewVolatilitySource.ListingDirectory()
    private var usDirectory = TradingViewVolatilitySource.ListingDirectory()
    private var didReadCache = false
    private var nextDirectoryRefresh = Date.distantPast
    private var directoryTask: Task<Void, Never>?
    private var directoryTaskID: UUID?

    func load(candidates: [RadarCompanyCandidate] = [], useTradingView: Bool, now: Date = Date()) async throws -> Snapshot {
        if store == nil { store = try BrokerTransactionStore(url: BrokerTransactionStore.defaultURL()) }
        guard let store else { return Snapshot(entries: [], fcfYields: [:]) }
        let trades = try await store.loadExecutedTransactions(since: Self.cutoff(now), through: now)
        readSymbolCacheIfNeeded()
        for company in candidates {
            guard let isin = company.isin, symbols[isin] == nil,
                  !isin.hasPrefix("US") || !MarketCandidateFilter.isGermanSymbol(company.symbol)
            else { continue }
            symbols[isin] = company.symbol
        }
        if useTradingView {
            await ensureListingDirectory(for: trades.compactMap { $0.isin }, now: now)
        }
        let directory = germanDirectory.symbolsByISIN.merging(usDirectory.symbolsByISIN) { _, us in us }
        let yields = useTradingView ? germanDirectory.fcfYields.merging(usDirectory.fcfYields) { _, us in us } : [:]
        let entries = Self.entries(from: trades, symbols: symbols.merging(directory) { saved, _ in saved }, now: now)
        return Snapshot(entries: Self.rank(entries, fcfYields: yields), fcfYields: yields)
    }

    /// Returns the downloaded full listing directory as normalized symbol → ISIN.
    /// Conflicting mappings are omitted rather than guessing which security an insider ticker means.
    func listingSymbolISINs() -> [String: String] {
        Self.listingMappings(german: germanDirectory, us: usDirectory, brokerSymbols: symbols)
    }

    static func listingMappings(
        german: TradingViewVolatilitySource.ListingDirectory,
        us: TradingViewVolatilitySource.ListingDirectory,
        brokerSymbols: [String: String]
    ) -> [String: String] {
        let directory = german.symbolsByISIN.merging(us.symbolsByISIN) { _, us in us }
        var mappings: [String: Set<String>] = [:]
        for (isin, symbol) in directory {
            mappings[RadarInsiderEIXFilter.normalized(symbol), default: []].insert(isin)
        }
        // Broker mappings may disambiguate a listed ticker, but cannot create a new eligible symbol.
        let listedSymbols = Set(directory.values.map(RadarInsiderEIXFilter.normalized))
        for (isin, symbol) in brokerSymbols {
            let normalized = RadarInsiderEIXFilter.normalized(symbol)
            if listedSymbols.contains(normalized) { mappings[normalized] = [isin] }
        }
        return mappings.compactMapValues { isins in isins.count == 1 ? isins.first : nil }
    }

    /// Shares one awaited directory refresh, including when TradingView scanning is disabled.
    func ensureListingDirectory(for identifiers: [String] = [], now: Date = Date()) async {
        readSymbolCacheIfNeeded()
        if let task = directoryTask {
            let id = directoryTaskID
            await task.value
            if directoryTaskID == id { directoryTask = nil; directoryTaskID = nil }
            return
        }
        guard now >= nextDirectoryRefresh, let cacheURL = try? mappingCacheURL() else { return }
        let id = UUID()
        let task = Task { await self.refreshDirectory(for: identifiers, cacheURL: cacheURL) }
        directoryTask = task
        directoryTaskID = id
        await task.value
        if directoryTaskID == id { directoryTask = nil; directoryTaskID = nil }
    }

    private func mappingCacheURL() throws -> URL {
        try BrokerTransactionStore.defaultURL().deletingLastPathComponent()
            .appendingPathComponent("mimitrends-trade-symbols.json")
    }

    private func readSymbolCacheIfNeeded() {
        guard !didReadCache else { return }
        didReadCache = true
        guard let url = try? mappingCacheURL(), let data = try? Data(contentsOf: url),
              let cached = try? JSONDecoder().decode([String: String].self, from: data) else { return }
        symbols = cached.compactMapValues { try? WatchlistStore.normalize($0) }
    }

    private func refreshDirectory(for identifiers: [String], cacheURL: URL) async {
        async let germany = try? TradingViewVolatilitySource().loadISINDirectory(.germany)
        async let unitedStates = try? TradingViewVolatilitySource().loadISINDirectory(.unitedStates)
        let (german, us) = await (germany, unitedStates)
        if let german { germanDirectory = german }
        if let us { usDirectory = us }
        let directory = germanDirectory.symbolsByISIN.merging(usDirectory.symbolsByISIN) { _, us in us }
        for isin in identifiers where symbols[isin] == nil { symbols[isin] = directory[isin] }
        if let data = try? JSONEncoder().encode(symbols) {
            try? data.write(to: cacheURL, options: .atomic)
        }
        nextDirectoryRefresh = Date().addingTimeInterval(german != nil && us != nil ? 3_600 : 300)
    }

    static func cutoff(_ now: Date) -> Date {
        calendar.date(byAdding: .month, value: -4, to: calendar.startOfDay(for: now)) ?? now
    }

    static func entries(from trades: [BrokerTradeExecution], symbols: [String: String], now: Date)
        -> [TradeHistoryWatchEntry] {
        let start = Int64(cutoff(now).timeIntervalSince1970)
        let end = Int64(now.timeIntervalSince1970)
        let inWindow = trades.filter { (start...end).contains($0.occurredAtEpochSeconds) }
        let grouped = Dictionary(grouping: inWindow) { $0.isin ?? $0.description }
        return grouped.compactMap { key, executions -> TradeHistoryWatchEntry? in
            guard executions.contains(where: { $0.type.caseInsensitiveCompare("Buy") == .orderedSame }),
                  let latest = executions.max(by: { $0.occurredAtEpochSeconds < $1.occurredAtEpochSeconds })
            else { return nil }
            let dates = executions.map { Date(timeIntervalSince1970: Double($0.occurredAtEpochSeconds)) }
            let calendar = Self.calendar
            let days = Set(dates.map { calendar.startOfDay(for: $0) }).count
            let months = Set(dates.map { calendar.dateComponents([.year, .month], from: $0) }).count
            return TradeHistoryWatchEntry(id: key, name: latest.description, symbol: symbols[key],
                tradingDays: days, latestTrade: Date(timeIntervalSince1970: Double(latest.occurredAtEpochSeconds)),
                isPriority: days >= 5 && months >= 3)
        }.sorted {
            if $0.isPriority != $1.isPriority { return $0.isPriority }
            if $0.latestTrade != $1.latestTrade { return $0.latestTrade > $1.latestTrade }
            if $0.tradingDays != $1.tradingDays { return $0.tradingDays > $1.tradingDays }
            return $0.id < $1.id
        }
    }

    /// Input order is the history rank. Blend within each existing priority group.
    static func rank(_ entries: [TradeHistoryWatchEntry], fcfYields: [String: Double]) -> [TradeHistoryWatchEntry] {
        [entries.filter(\.isPriority), entries.filter { !$0.isPriority }].flatMap { group in
            group.enumerated().map { index, original in
                var entry = original
                entry.fcfYield = entry.symbol.flatMap { fcfYields[$0] }
                let history = 1 - Double(index) / Double(max(1, group.count - 1))
                let financial = min(0.10, max(-0.10, entry.fcfYield ?? 0)) / 0.20 + 0.5
                return (entry: entry, score: 0.8 * history + 0.2 * financial)
            }.sorted { $0.score > $1.score }.map(\.entry)
        }
    }

    static func rankDiscovery(_ symbols: [String], fcfYields: [String: Double]) -> [String] {
        let peerGroupSize = 4
        func yield(_ symbol: String) -> Double {
            guard let value = fcfYields[symbol], value.isFinite else { return 0 }
            return value
        }
        // Keep the market ranking between groups of nearby candidates.
        return stride(from: 0, to: symbols.count, by: peerGroupSize).flatMap { start in
            symbols[start..<min(start + peerGroupSize, symbols.count)]
                .sorted { yield($0) > yield($1) }
        }
    }

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .gmt
        return calendar
    }
}
