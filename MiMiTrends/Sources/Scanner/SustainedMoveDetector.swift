struct SmoothRiseSettings: Sendable {
    var movePercent = RadarScanThresholdDefaults.smoothRisePercent
    var windowMinutes: Int64 = Int64(RadarScanThresholdDefaults.smoothRiseWindowMinutes)
    var maximumPullbackPercent = RadarScanThresholdDefaults.smoothRiseMaximumPullbackPercent
    var minimumTurnover = 50_000_000.0
    var minimumPrice = 5.0
}

enum SmoothRiseDetector {
    private static let sampleInterval = 5
    private static let maximumSampleRisePercent = 0.75
    private static let minimumRisingSampleRatio = 0.60

    static func detect(
        symbol: String,
        bars: [MinuteBar],
        nowEpochSeconds: Int64,
        settings: SmoothRiseSettings = SmoothRiseSettings(),
        dataStatus: String? = nil,
        observedAtEpochSeconds: Int64? = nil
    ) -> ScanResult? {
        let windowSeconds = settings.windowMinutes * 60
        let valid = bars.filter {
            $0.isValid && $0.symbol == symbol &&
                $0.minuteEpochSeconds >= nowEpochSeconds - windowSeconds - 600 &&
                $0.minuteEpochSeconds <= nowEpochSeconds
        }.sorted { $0.minuteEpochSeconds < $1.minuteEpochSeconds }
        guard let end = valid.last,
              end.minuteEpochSeconds >= nowEpochSeconds - 600,
              end.close >= settings.minimumPrice,
              let startIndex = valid.lastIndex(where: {
                  $0.minuteEpochSeconds <= end.minuteEpochSeconds - windowSeconds
              }) else { return nil }

        let eventBars = valid[startIndex...]
        let start = valid[startIndex]
        guard end.minuteEpochSeconds - start.minuteEpochSeconds <= windowSeconds + 60,
              eventBars.count >= 20 else { return nil }
        let reported = eventBars.filter { $0.volumeStatus == .reported && $0.volume > 0 }
        guard settings.minimumTurnover <= 0 || (reported.count >= 15 &&
              reported.reduce(0, { $0 + $1.close * $1.volume }) >= settings.minimumTurnover) else {
            return nil
        }

        let change = (end.close / start.close - 1) * 100
        guard change >= settings.movePercent else { return nil }

        guard !zip(eventBars, eventBars.dropFirst()).contains(where: {
                  $0.1.minuteEpochSeconds - $0.0.minuteEpochSeconds > 300
              }), isSmoothRise(Array(eventBars), maximumPullbackPercent: settings.maximumPullbackPercent) else {
            return nil
        }

        return MarketSignalFactory.make(
            symbol: symbol, bars: Array(eventBars), start: start, end: end,
            eventBarCount: eventBars.count, changePercent: change,
            source: "Smooth rise",
            displayPrice: end.close, nowEpochSeconds: nowEpochSeconds,
            anomalyScore: 90, dataStatus: dataStatus, observedAtEpochSeconds: observedAtEpochSeconds
        )
    }

    private static func isSmoothRise(
        _ bars: [MinuteBar], maximumPullbackPercent: Double
    ) -> Bool {
        var peak = bars[0].close
        var maximumPullback = 0.0
        for bar in bars {
            peak = max(peak, bar.close)
            maximumPullback = max(maximumPullback, (peak / bar.close - 1) * 100)
        }
        guard maximumPullback <= maximumPullbackPercent else { return false }

        var samples = [bars[0]]
        for bar in bars.dropFirst() where
            bar.minuteEpochSeconds - samples[samples.count - 1].minuteEpochSeconds >= Int64(sampleInterval * 60) {
            samples.append(bar)
        }
        if let last = bars.last, samples.last?.minuteEpochSeconds != last.minuteEpochSeconds {
            samples.append(last)
        }
        guard samples.count > 1 else { return false }
        let changes = zip(samples, samples.dropFirst()).map { ($1.close / $0.close - 1) * 100 }
        let risingRatio = Double(changes.filter { $0 >= 0.01 }.count) / Double(changes.count)
        let largestRise = changes.max() ?? 0
        return risingRatio >= minimumRisingSampleRatio && largestRise <= maximumSampleRisePercent
    }
}
