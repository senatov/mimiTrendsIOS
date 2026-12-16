import Foundation

struct LSQuoteObservation: Sendable {
    let instrumentID: String
    let observedAtMillis: Int64
    let bid: Double
    let ask: Double
    var midpoint: Double { (bid + ask) / 2 }
}

/// Detects executable quote movement without inventing trades or volume.
enum LSQuoteMoveDetector {
    static func dailyRise(_ quote: MarketPageQuote, nowMillis: Int64,
                          settings: RadarScanPreferences) -> ScanResult? {
        guard quote.isValid, quote.sourceCurrency == "EUR", quote.bidEUR >= settings.minimumPrice,
              (-30_000...90_000).contains(nowMillis - quote.observedAtMillis),
              let change = quote.dailyChangePercent, change.isFinite,
              change >= settings.sustainedMovePercent else { return nil }
        let end = LSQuoteObservation(instrumentID: quote.identifier, observedAtMillis: quote.observedAtMillis,
                                     bid: quote.bidEUR, ask: quote.askEUR)
        return result(end, change: change, reference: end.midpoint / (1 + change / 100),
                      source: "L&S daily rise", window: "1D", nowMillis: nowMillis)
    }

    static func detect(_ rows: [LSQuoteObservation], nowMillis: Int64,
                       settings: RadarScanPreferences) -> ScanResult? {
        evaluate(rows, nowMillis: nowMillis, settings: settings).signal
    }

    static func evaluate(_ rows: [LSQuoteObservation], nowMillis: Int64,
                         settings: RadarScanPreferences) -> (signal: ScanResult?, reason: String) {
        let rows = rows.sorted { $0.observedAtMillis < $1.observedAtMillis }
        guard let end = rows.last else { return (nil, "noHistory") }
        guard end.observedAtMillis <= nowMillis + 30_000,
              nowMillis - end.observedAtMillis <= 90_000 else { return (nil, "staleQuote") }
        guard end.bid >= settings.minimumPrice else { return (nil, "minimumPrice") }
        var hasContinuousWindow = false
        var hasQuoteGap = false
        let windows = [(settings.crashWindowMinutes, settings.crashPercent, false),
                       (settings.sustainedCrashWindowMinutes, settings.sustainedCrashPercent, false),
                       (settings.riseWindowMinutes, settings.risePercent, true)]
        for (minutes, threshold, rising) in windows {
            let cutoff = end.observedAtMillis - Int64(minutes) * 60_000
            let window = rows.filter { $0.observedAtMillis >= cutoff - 30_000 }
            guard let start = window.first, window.count >= 3,
                  start.observedAtMillis <= cutoff + 30_000,
                  window.allSatisfy({ $0.instrumentID == end.instrumentID &&
                      $0.bid.isFinite && $0.ask.isFinite && $0.bid > 0 && $0.ask >= $0.bid }) else { continue }
            if zip(window, window.dropFirst()).contains(where: {
                $1.observedAtMillis - $0.observedAtMillis > 90_000
            }) {
                hasQuoteGap = true
                continue
            }
            hasContinuousWindow = true
            let change = ((rising ? end.bid / start.ask : end.ask / start.bid) - 1) * 100
            guard rising ? change >= threshold : change <= -threshold else { continue }
            return (result(end, change: change, reference: start.midpoint,
                           source: rising ? "L&S quote rise" : "L&S quote drop",
                           window: "\(minutes)m", nowMillis: nowMillis), "signal")
        }
        return (nil, hasContinuousWindow ? "belowThreshold" : hasQuoteGap ? "quoteGap" : "shortHistory")
    }

    private static func result(_ end: LSQuoteObservation, change: Double, reference: Double,
                               source: String, window: String, nowMillis: Int64) -> ScanResult {
        ScanResult(
            symbol: "LS:\(end.instrumentID)", price: end.midpoint, priceCurrency: "EUR",
            anomalyScore: 0, priceAnomaly: nil, volumeAnomaly: nil, rangeAnomaly: nil,
            relativeVolume: nil, candleBodyRatio: 0, windowChangePercent: change,
            windowVolume: 0, sessionVolume: 0, sessionTurnover: 0,
            signalAgeMinutes: Int(max(0, nowMillis - end.observedAtMillis) / 60_000),
            signalSource: source,
            updatedAtMillis: end.observedAtMillis, dataStatus: "QUOTE_NO_VOLUME",
            signalWindowLabel: window, signalPrice: reference,
            signalEpochMillis: end.observedAtMillis, bidPrice: end.bid, askPrice: end.ask,
            executableQuoteAtMillis: end.observedAtMillis,
            entryQualityLabel: "Quote movement · volume unavailable",
            analysisUpdatedAtMillis: end.observedAtMillis, scanEvaluatedAtMillis: nowMillis
        )
    }
}
