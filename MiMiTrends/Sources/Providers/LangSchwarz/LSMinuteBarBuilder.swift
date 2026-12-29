import Foundation

/// Aggregates real-time Lang & Schwarz mid-quote samples into minute bars.
///
/// L&S provides bid/ask quotes without volume. The midpoint of each quote sample
/// is accumulated per calendar minute; when the minute rolls over, the completed
/// bar (OHLC from mid-price samples, volume marked missing) is written to the
/// shared MarketBarStore. This gives German listings real-time candles instead
/// of the 15-minute-delayed Yahoo feed.
actor LSMinuteBarBuilder {
    static let shared = LSMinuteBarBuilder()

    /// A single mid-price observation from an L&S quote poll.
    struct Sample: Sendable {
        let yahooSymbol: String
        let midpointEUR: Double
        let observedAtMillis: Int64
    }

    /// Accumulated samples for one symbol within the current minute.
    private struct MinuteAccumulator {
        let minuteEpochSeconds: Int64
        var open: Double
        var high: Double
        var low: Double
        var close: Double
        var sampleCount: Int

        init(minuteEpochSeconds: Int64, price: Double) {
            self.minuteEpochSeconds = minuteEpochSeconds
            self.open = price
            self.high = price
            self.low = price
            self.close = price
            self.sampleCount = 1
        }

        mutating func add(_ price: Double) {
            high = max(high, price)
            low = min(low, price)
            close = price
            sampleCount += 1
        }

        func toBar(symbol: String) -> MinuteBar {
            MinuteBar(
                symbol: symbol,
                minuteEpochSeconds: minuteEpochSeconds,
                open: open, high: high, low: low, close: close,
                volume: 0,
                volumeStatus: .missing,
                currency: "EUR"
            )
        }
    }

    /// symbol → accumulator for the currently forming minute
    private var accumulators: [String: MinuteAccumulator] = [:]
    /// symbol → last completed minute written to the store
    private var lastWrittenMinute: [String: Int64] = [:]
    /// L&S path → Yahoo symbol mapping cache (populated by the resolver)
    private var pathToSymbol: [String: String] = [:]

    init() {}

    /// Registers a known mapping from an L&S page path to its Yahoo candle symbol.
    func registerMapping(path: String, yahooSymbol: String) {
        pathToSymbol[path] = yahooSymbol
    }

    /// Returns the cached Yahoo symbol for an L&S page path, if known.
    func yahooSymbol(forPath path: String) -> String? {
        pathToSymbol[path]
    }

    /// Ingests a batch of mid-price samples. Completed minute bars are returned
    /// so the caller can persist them; the current (still forming) minute is kept.
    @discardableResult
    func ingest(_ samples: [Sample], nowMillis: Int64) -> [MinuteBar] {
        var completed: [MinuteBar] = []
        for sample in samples {
            guard sample.midpointEUR.isFinite, sample.midpointEUR > 0 else { continue }
            let minute = sample.observedAtMillis / 60_000 * 60
            if var acc = accumulators[sample.yahooSymbol] {
                if acc.minuteEpochSeconds == minute {
                    acc.add(sample.midpointEUR)
                    accumulators[sample.yahooSymbol] = acc
                } else if acc.minuteEpochSeconds < minute {
                    // Previous minute is complete — emit it and start a new one.
                    completed.append(acc.toBar(symbol: sample.yahooSymbol))
                    accumulators[sample.yahooSymbol] = MinuteAccumulator(
                        minuteEpochSeconds: minute, price: sample.midpointEUR)
                }
                // Samples for older minutes than the accumulator are ignored (late arrival).
            } else {
                accumulators[sample.yahooSymbol] = MinuteAccumulator(
                    minuteEpochSeconds: minute, price: sample.midpointEUR)
            }
        }
        // Flush any accumulator whose minute has fully elapsed (no new sample arrived).
        let currentMinute = nowMillis / 60_000 * 60
        for (symbol, acc) in accumulators where acc.minuteEpochSeconds < currentMinute {
            if lastWrittenMinute[symbol] != acc.minuteEpochSeconds {
                completed.append(acc.toBar(symbol: symbol))
                lastWrittenMinute[symbol] = acc.minuteEpochSeconds
            }
            accumulators[symbol] = MinuteAccumulator(
                minuteEpochSeconds: currentMinute, price: acc.close)
        }
        for bar in completed {
            lastWrittenMinute[bar.symbol] = bar.minuteEpochSeconds
        }
        return completed
    }

    /// Returns the currently forming (incomplete) bar for a symbol, if any.
    func currentBar(symbol: String) -> MinuteBar? {
        accumulators[symbol]?.toBar(symbol: symbol)
    }

    /// Clears all accumulated state (e.g. on market close).
    func reset() {
        accumulators.removeAll()
        lastWrittenMinute.removeAll()
    }
}
