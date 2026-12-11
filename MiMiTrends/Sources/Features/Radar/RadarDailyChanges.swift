import Foundation

enum RadarChangePeriod: String, CaseIterable {
    case day = "1D"
    case week = "1W"
    case month = "1M"

    var sessions: Int {
        switch self {
        case .day: 1
        case .week: 5
        case .month: 21
        }
    }

    var accessibilityTitle: String {
        switch self {
        case .day: "One trading session"
        case .week: "Five trading sessions"
        case .month: "Twenty-one trading sessions"
        }
    }
}

struct RadarDailyChangeReference: Hashable, Sendable {
    let symbol: String
    let sessionStart: Date

    private static func calendar(for symbol: String) -> Calendar {
        let market: RadarTradingMarket = MarketCandidateFilter.isGermanSymbol(symbol) ? .germany : .unitedStates
        return market.calendar
    }

    init(symbol: String, priceTime: Date) {
        self.symbol = symbol
        sessionStart = Self.calendar(for: symbol).startOfDay(for: priceTime)
    }

    func previousCloses(from bars: [MinuteBar]) -> [Double] {
        let calendar = Self.calendar(for: symbol)
        var seen = Set<Date>()
        return bars.sorted { $0.minuteEpochSeconds > $1.minuteEpochSeconds }.compactMap { bar in
            guard bar.symbol == symbol, bar.isValid else { return nil }
            let date = Date(timeIntervalSince1970: Double(bar.minuteEpochSeconds))
            // Yahoo timestamps the in-progress daily candle within the current session.
            guard date < sessionStart, seen.insert(calendar.startOfDay(for: date)).inserted else { return nil }
            return bar.close
        }
    }

    static func change(_ period: RadarChangePeriod, price: Double, previousCloses: [Double]) -> Double? {
        guard price.isFinite, price > 0, previousCloses.count >= period.sessions else { return nil }
        return (price / previousCloses[period.sessions - 1] - 1) * 100
    }
}

actor RadarDailyBarCache {
    static let shared: RadarDailyBarCache = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        let source = YahooRadarSource(session: URLSession(configuration: configuration))
        return RadarDailyBarCache { try await source.radarDailyBars(symbol: $0) }
    }()

    private let load: @Sendable (String) async throws -> [MinuteBar]
    private var cached: [RadarDailyChangeReference: (bars: [MinuteBar], expires: ContinuousClock.Instant)] = [:]
    private var pending: [RadarDailyChangeReference: Task<[MinuteBar], Never>] = [:]

    init(load: @escaping @Sendable (String) async throws -> [MinuteBar]) {
        self.load = load
    }

    func bars(for reference: RadarDailyChangeReference) async -> [MinuteBar] {
        let now = ContinuousClock.now
        if let entry = cached[reference], entry.expires > now { return entry.bars }
        if let request = pending[reference] { return await request.value }
        cached = cached.filter { $0.value.expires > now }
        let request = Task { [load] in
            (try? await load(reference.symbol)) ?? []
        }
        pending[reference] = request
        let bars = await request.value
        cached[reference] = (bars, ContinuousClock.now + .seconds(bars.isEmpty ? 240 : 43_200))
        pending[reference] = nil
        return bars
    }
}
