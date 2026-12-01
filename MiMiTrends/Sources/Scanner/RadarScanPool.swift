import Foundation

enum RadarScanPool {
    static let maximumSymbols = 255
    static let maximumShortDrops = 24
    private static let maximumActiveUS = 96
    private static let maximumActiveGerman = 64
    private static let maximumStrongRisers = 24

    static func withRetainedSymbols(
        _ retained: [String], ranked: [String], watchlist: [String] = [], drops: [String] = [],
        instrumentISINs: [String: String] = [:]
    ) -> [String] {
        let urgent = Array(distinctListings(drops, instrumentISINs: instrumentISINs).prefix(maximumShortDrops))
        // Claim the short-drop listing first when another venue of that security is watched.
        let preferred = distinctListings(urgent + watchlist + retained, instrumentISINs: instrumentISINs)
        let available = Set(preferred)
        let watched = watchlist.filter { available.contains($0) }.uniqued()
        let recent = retained.filter { available.contains($0) }.uniqued()
        let ordered = Array(watched.prefix(16)) + urgent + Array(recent.prefix(16)) + watched + ranked
        return Array(distinctListings(ordered, instrumentISINs: instrumentISINs).prefix(maximumSymbols))
    }

    static func distinctListings(_ symbols: [String], instrumentISINs: [String: String]) -> [String] {
        var seen = Set<String>()
        return symbols.filter { symbol in
            let key = instrumentISINs[symbol].map { "isin:\($0)" } ?? "symbol:\(symbol)"
            return seen.insert(key).inserted
        }
    }

    static func prioritizedSymbols(activeUS: [String], activeGerman: [String],
                                   strongUS: [String] = [], strongGerman: [String] = [],
                                   volatileUS: [String], volatileGerman: [String],
                                   germanOpen: Bool, usOpen: Bool, fcfYields: [String: Double] = [:],
                                   excluded: Set<String> = [], candidateLimit: Int = maximumSymbols) -> [String] {
        func ranked(_ symbols: [String], marketOpen: Bool, limit: Int? = nil) -> [String] {
            guard marketOpen else { return [] }
            let supported = symbols.filter {
                !excluded.contains($0) && MarketCandidateFilter.supportsYahooBars(symbol: $0)
            }
            return TradeHistoryWatchlist.rankDiscovery(
                Array(supported.prefix(limit ?? supported.count)), fcfYields: fcfYields
            )
        }
        let strong = MarketRadarScanner.interleave(
            ranked(strongUS, marketOpen: usOpen), ranked(strongGerman, marketOpen: germanOpen),
            limit: maximumStrongRisers
        )
        let active = MarketRadarScanner.interleave(
            ranked(activeUS, marketOpen: usOpen, limit: maximumActiveUS),
            ranked(activeGerman, marketOpen: germanOpen, limit: maximumActiveGerman),
            limit: maximumActiveUS + maximumActiveGerman
        )
        let volatility = MarketRadarScanner.interleave(
            ranked(volatileUS, marketOpen: usOpen), ranked(volatileGerman, marketOpen: germanOpen),
            limit: candidateLimit
        )
        return Array((strong + active + volatility).uniqued().prefix(candidateLimit))
    }

    static func symbols(baseline: [String], yahoo: [String], secondary: [String], german: [String],
                        germanOpen: Bool, usOpen: Bool = true, excluded: Set<String> = []) -> [String] {
        func eligible(_ symbols: [String]) -> [String] {
            symbols.filter {
                !excluded.contains($0) && MarketCandidateFilter.supportsYahooBars(symbol: $0) &&
                    (MarketCandidateFilter.isGermanSymbol($0) ? germanOpen : usOpen)
            }
        }
        let extra = MarketRadarScanner.interleave(eligible(yahoo), eligible(secondary), limit: maximumSymbols)
        let mixed = MarketRadarScanner.interleave(extra, eligible(german), limit: maximumSymbols)
        return MarketRadarScanner.interleave(eligible(baseline), mixed, limit: maximumSymbols)
    }
}

private extension Array where Element == String {
    func uniqued() -> [String] {
        var seen = Set<String>()
        return filter { seen.insert($0).inserted }
    }
}
