import Foundation

/// A change from a local closing extreme, compared with earlier returns of equal duration.
enum DirectionalChange {
    static let rebound = "Price rebound"
    static let pullback = "Price pullback"
    static let sources: Set<String> = [rebound, pullback]

    struct Leg {
        let pivot: MinuteBar
        let end: MinuteBar
        let minutes: Int
        let change: Double
    }

    static func legs(_ bars: [MinuteBar], settings: RadarScanPreferences) -> [Leg] {
        guard let last = bars.last, last.close >= settings.minimumPrice else { return [] }
        let limit = max(settings.riseWindowMinutes, settings.crashWindowMinutes)
        let tail = Array(bars.suffix(2 * limit + 1))
        guard tail.count >= 3 else { return [] }
        var result: [Leg] = []
        for minutes in 1...min(limit, tail.count - 2) {
            let index = tail.count - 1 - minutes
            let pivot = tail[index]
            let delta = last.close - pivot.close
            let change = delta / pivot.close * 100
            let rising = delta > 0
            guard rising ? minutes <= settings.riseWindowMinutes && change >= settings.risePercent
                         : minutes <= settings.crashWindowMinutes && -change >= settings.crashPercent else { continue }
            let start = max(0, index - (rising ? settings.crashWindowMinutes : settings.riseWindowMinutes))
            let before = tail[start..<index]
            guard let extreme = rising ? before.map(\.close).max() : before.map(\.close).min(),
                  tail[start].minuteEpochSeconds + Int64(tail.count - 1 - start) * 60 == last.minuteEpochSeconds,
                  tail[start...].allSatisfy({ rising ? $0.close >= pivot.close : $0.close <= pivot.close }),
                  abs(pivot.close / extreme - 1) * 100 >= (rising ? settings.crashPercent : settings.risePercent),
                  abs(delta) >= 0.5 * abs(extreme - pivot.close) else { continue }
            result.append(Leg(pivot: pivot, end: last, minutes: minutes, change: change))
        }
        return result
    }

    static func detect(_ current: [MinuteBar], prior: [MinuteBar], now: Int64, observed: Int64,
                       settings: RadarScanPreferences) -> ScanResult? {
        for leg in legs(current, settings: settings) {
            let history = prior + current.prefix {
                $0.minuteEpochSeconds < leg.pivot.minuteEpochSeconds
            }
            guard let score = rank(history, minutes: leg.minutes, change: leg.change) else { continue }
            return MarketSignalFactory.make(symbol: leg.end.symbol, bars: current, start: leg.pivot, end: leg.end,
                eventBarCount: leg.minutes + 1, changePercent: leg.change, source: leg.change > 0 ? rebound : pullback,
                displayPrice: leg.end.close, nowEpochSeconds: now, anomalyScore: score,
                dataStatus: StatisticalCandleDetector.priceStatus, observedAtEpochSeconds: observed)
        }
        return nil
    }

    static func rank(_ earlier: [MinuteBar], minutes: Int, change: Double) -> Double? {
        let history = earlier.suffix(1_200)
        let returns = zip(history, history.dropFirst(minutes)).compactMap { a, b -> Double? in
            guard b.minuteEpochSeconds - a.minuteEpochSeconds == Int64(minutes * 60) else { return nil }
            return abs(b.close / a.close - 1) * 100
        }
        guard returns.count >= 200 else { return nil }
        let tail = Double(1 + returns.filter { $0 >= abs(change) }.count) / Double(returns.count + 1)
        guard tail <= 0.02 else { return nil }
        return 100 * (1 - tail)
    }
}
