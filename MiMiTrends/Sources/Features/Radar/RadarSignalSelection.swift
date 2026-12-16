import Foundation

enum RadarSignalSelection {
    static func hasVerifiedOrigin(_ signal: ScanResult, currentSymbols: Set<String>) -> Bool {
        currentSymbols.contains(signal.symbol) ||
            signal.dataStatus == YahooCandleSignalPipeline.preMarketPriceStatus ||
            signal.dataStatus == YahooCandleSignalPipeline.volumeValidatedStatus ||
            signal.dataStatus == YahooCandleSignalPipeline.delayedVolumeValidatedStatus
    }

    static func withGermanReserve(
        _ confirmed: [ScanResult], watch: [ScanResult], limit: Int, instrumentISINs: [String: String] = [:]
    ) -> [ScanResult] {
        guard limit > 0 else { return [] }
        let identities = knownIdentities(in: confirmed, fallback: instrumentISINs)
        let unique = newestPerInstrument(confirmed, identities: identities)
        var seen = Set(unique.map { instrumentKey($0, identities: identities) })
        let german = unique.filter { MarketCandidateFilter.isGermanSymbol($0.symbol) }
        let reserve = Array((german.isEmpty ? watch.filter {
            seen.insert(instrumentKey($0, identities: identities)).inserted
        } : german).prefix(min(5, limit)))
        let excluded = Set(reserve.map(\.symbol))
        let others = unique.filter { !excluded.contains($0.symbol) }
        let capacity = max(0, limit - reserve.count)
        return (reserve + Array(others.prefix(capacity))).sorted { $0.signalEpochMillis > $1.signalEpochMillis }
    }

    static func displayHistory(
        _ history: [ScanResult], since cutoff: Int64, limit: Int,
        preferences: RadarScanPreferences = RadarScanPreferences(),
        latestBars: [String: MinuteBar] = [:],
        instrumentISINs: [String: String] = [:],
        nowMillis: Int64 = Int64(Date().timeIntervalSince1970 * 1_000)
    ) -> [ScanResult] {
        let qualified = history.filter {
            $0.signalEpochMillis >= cutoff && qualifies($0, preferences: preferences)
        }
        let identities = knownIdentities(in: history, fallback: instrumentISINs)
        // Retire earlier events even if the latest event has since lost confirmation.
        return Array(newestPerInstrument(qualified, identities: identities).lazy.compactMap {
            validated($0, latest: latestBars[$0.symbol], nowMillis: nowMillis)
        }.prefix(max(0, limit)))
    }

    private static func knownIdentities(in signals: [ScanResult], fallback: [String: String]) -> [String: String] {
        let saved = signals.sorted { $0.signalEpochMillis > $1.signalEpochMillis }.compactMap { signal in
            signal.instrumentISIN.map { (signal.symbol, $0) }
        }
        return Dictionary(saved, uniquingKeysWith: { newest, _ in newest })
            .merging(fallback, uniquingKeysWith: { saved, _ in saved })
    }

    private static func instrumentKey(_ signal: ScanResult, identities: [String: String]) -> String {
        (signal.instrumentISIN ?? identities[signal.symbol]).map { "isin:\($0)" } ?? "symbol:\(signal.symbol)"
    }

    private static func newestPerInstrument(_ signals: [ScanResult], identities: [String: String]) -> [ScanResult] {
        let ordered = signals.sorted { left, right in
            if left.signalEpochMillis != right.signalEpochMillis {
                return left.signalEpochMillis > right.signalEpochMillis
            }
            let leftDelayed = left.dataStatus == YahooCandleSignalPipeline.delayedVolumeValidatedStatus
            let rightDelayed = right.dataStatus == YahooCandleSignalPipeline.delayedVolumeValidatedStatus
            if leftDelayed != rightDelayed { return !leftDelayed }
            return left.symbol < right.symbol
        }
        var seen = Set<String>()
        return ordered.filter { seen.insert(instrumentKey($0, identities: identities)).inserted }
    }

    private static func qualifies(_ signal: ScanResult, preferences: RadarScanPreferences) -> Bool {
        guard !["QUOTE_NO_VOLUME", "BOERSE_PRICE_NO_VOLUME", "FINNHUB_LIVE"].contains(signal.dataStatus),
              !signal.symbol.hasPrefix("LS:") else { return false }
        let source = signal.signalSource.lowercased()
        guard !["rapid rise", "sharp rebound", "sustained rise"].contains(source) else { return false }
        let multiHourRise = MultiHourRiseDetector.source.lowercased()
        let requiresVolume = ["rapid crash", "confirmed reversal", "smooth rise", multiHourRise].contains(source)
        let validatedYahoo = signal.dataStatus == YahooCandleSignalPipeline.volumeValidatedStatus ||
            signal.dataStatus == YahooCandleSignalPipeline.delayedVolumeValidatedStatus
        if signal.dataStatus == YahooCandleSignalPipeline.preMarketPriceStatus {
            return signal.signalSource == "Pre-market price move" &&
                (Int(signal.signalWindowLabel.prefix { $0.isNumber }) ?? 0) <= 5
        }
        guard validatedYahoo || !(requiresVolume || signal.dataStatus.hasPrefix("YAHOO_CANDLES")) else { return false }
        let minutes = Int(signal.signalWindowLabel.prefix { $0.isNumber }) ?? Int.max
        if StatisticalCandleDetector.sources.contains(signal.signalSource) {
            guard validatedYahoo else { return false }
            if signal.signalSource == StatisticalCandleDetector.trend {
                return (preferences.sustainedMoveWindowMinutes...preferences.sustainedMoveWindowMinutes + 1).contains(minutes)
                    && signal.windowChangePercent >= preferences.sustainedMovePercent
            }
            return minutes == 1 && (signal.signalSource == StatisticalCandleDetector.up
                ? signal.windowChangePercent >= preferences.risePercent
                : signal.windowChangePercent <= -preferences.crashPercent)
        }
        if source == "smooth rise" {
            return minutes >= preferences.sustainedMoveWindowMinutes &&
                minutes <= preferences.sustainedMoveWindowMinutes + 1 &&
                signal.windowChangePercent >= preferences.sustainedMovePercent
        }
        if validatedYahoo && minutes > (source == multiHourRise ? 360 : 30) { return false }
        guard source == "rapid crash" else { return true }
        let threshold = minutes <= preferences.crashWindowMinutes
            ? preferences.crashPercent : preferences.sustainedCrashPercent
        return abs(signal.windowChangePercent) >= threshold
    }

    private static func validated(_ original: ScanResult, latest: MinuteBar?, nowMillis: Int64) -> ScanResult? {
        var signal = original
        let source = signal.signalSource.lowercased()
        let evaluationMillis = RadarMarketDataPolicy.evaluationTime(
            symbol: signal.symbol, now: nowMillis / 1_000
        ) * 1_000
        if signal.dataStatus == YahooCandleSignalPipeline.preMarketPriceStatus,
           (RadarTradingMarket.unitedStates.phase(at: Date(timeIntervalSince1970: Double(nowMillis) / 1_000)) != .preMarket ||
            evaluationMillis - signal.signalEpochMillis > 600_000) { return nil }
        if StatisticalCandleDetector.sources.contains(signal.signalSource) {
            let trend = signal.signalSource == StatisticalCandleDetector.trend
            guard (60_000...(trend ? 600_000 : 300_000)).contains(evaluationMillis - signal.signalEpochMillis) else { return nil }
            if let latest, latest.isValid, latest.minuteEpochSeconds > signal.signalEpochMillis / 1_000,
               (latest.minuteEpochSeconds + 60) * 1_000 <= evaluationMillis {
                let midpoint = (signal.signalPrice + signal.price) / 2
                if signal.windowChangePercent > 0 ? latest.close < midpoint : latest.close > midpoint { return nil }
            }
        }
        let latestAtMillis = latest.map { ($0.minuteEpochSeconds + 60) * 1_000 }
        guard let latest, latest.isValid, let latestAtMillis,
              latestAtMillis > signal.signalEpochMillis,
              latestAtMillis <= evaluationMillis + 60_000,
              evaluationMillis - latestAtMillis <= 600_000 else {
            let needsFreshConfirmation = source == "confirmed reversal" || source == "smooth rise"
            return needsFreshConfirmation && evaluationMillis - signal.signalEpochMillis > 600_000
                ? nil : signal
        }
        if source == "rapid crash", latest.close >= signal.signalPrice { return nil }
        if signal.dataStatus == YahooCandleSignalPipeline.preMarketPriceStatus,
           (signal.windowChangePercent < 0 ? latest.close >= signal.signalPrice : latest.close <= signal.signalPrice) {
            return nil
        }
        if source == "confirmed reversal", latest.minuteEpochSeconds > signal.signalEpochMillis / 1_000,
           latest.close < signal.price { return nil }
        if ["smooth rise", MultiHourRiseDetector.source.lowercased()].contains(source),
           latest.close < signal.signalPrice + (signal.price - signal.signalPrice) * 0.5 { return nil }
        signal.currentPrice = latest.close
        signal.currentPriceSource = "Yahoo candle"
        signal.currentPriceAtMillis = latestAtMillis
        return signal
    }
}

enum RadarGermanWatchCandidates {
    static let source = "German watch candidate"
    static let dataStatus = "GERMAN_RELAXED_WATCH"

    static func load(symbols: Set<String>, now: Date, settings: RadarScanPreferences) async -> [ScanResult] {
        guard !symbols.isEmpty, let store = try? MarketBarStore(url: MarketBarStore.defaultURL()) else { return [] }
        let nowSeconds = Int64(now.timeIntervalSince1970)
        let evaluationTime = RadarMarketDataPolicy.evaluationTime(symbol: "SAP.DE", now: nowSeconds)
        var barsBySymbol: [String: [MinuteBar]] = [:]
        for symbol in symbols.sorted() {
            if Task.isCancelled { return [] }
            barsBySymbol[symbol] = try? await store.loadRecentMinuteBars(
                symbol: symbol, fromEpochSeconds: evaluationTime - 15 * 60,
                throughEpochSeconds: evaluationTime, limit: 30
            )
        }
        return select(barsBySymbol: barsBySymbol, now: now, settings: settings)
    }

    static func select(barsBySymbol: [String: [MinuteBar]], now: Date,
                       settings: RadarScanPreferences) -> [ScanResult] {
        let evaluationTime = RadarMarketDataPolicy.evaluationTime(
            symbol: "SAP.DE", now: Int64(now.timeIntervalSince1970))
        let windowMinutes = max(5, settings.crashWindowMinutes, settings.riseWindowMinutes)
        let windowSeconds = Int64(windowMinutes * 60)
        let available = barsBySymbol.compactMap { entry -> ScanResult? in
            let (symbol, bars) = entry
            guard MarketCandidateFilter.isGermanSymbol(symbol),
                  let latest = bars.last(where: { $0.minuteEpochSeconds + 60 <= evaluationTime }),
                  latest.isValid, latest.close >= settings.minimumPrice,
                  latest.minuteEpochSeconds >= evaluationTime - 600,
                  latest.volumeStatus == .reported, latest.volume > 0 else { return nil }
            let anchors = bars.filter {
                let span = latest.minuteEpochSeconds - $0.minuteEpochSeconds
                return span >= 60 && span <= windowSeconds && $0.isValid &&
                    $0.volumeStatus == .reported && $0.volume > 0 && $0.close > 0
            }
            guard let anchor = anchors.max(by: {
                abs(latest.close / $0.close - 1) < abs(latest.close / $1.close - 1)
            }) else { return nil }
            let change = (latest.close / anchor.close - 1) * 100
            guard abs(change) > 0.0001 else { return nil }
            let timestamp = latest.minuteEpochSeconds * 1_000
            return ScanResult(symbol: symbol, price: latest.close, priceCurrency: "EUR",
                anomalyScore: 0, priceAnomaly: nil, volumeAnomaly: nil, rangeAnomaly: nil,
                relativeVolume: nil, candleBodyRatio: 0, windowChangePercent: change,
                windowVolume: 0, sessionVolume: 0, sessionTurnover: 0, signalAgeMinutes: 0,
                signalSource: source, updatedAtMillis: timestamp, dataStatus: dataStatus,
                signalWindowLabel: "\(windowMinutes)m", signalPrice: anchor.close,
                signalEpochMillis: timestamp,
                entryQualityLabel: "Watch candidate · relaxed movement threshold",
                entryQualityDetails: "Recent German candle movement; confirmed signal rules were not met.")
        }.sorted {
            abs($0.windowChangePercent) == abs($1.windowChangePercent)
                ? $0.signalEpochMillis > $1.signalEpochMillis
                : abs($0.windowChangePercent) > abs($1.windowChangePercent)
        }
        var threshold = min(settings.crashPercent, settings.risePercent)
        while threshold > 0.01 && available.filter({ abs($0.windowChangePercent) >= threshold }).count < 3 {
            threshold *= 0.75
        }
        if available.filter({ abs($0.windowChangePercent) >= threshold }).count < 3 { threshold = 0 }
        return Array(available.filter { abs($0.windowChangePercent) >= threshold }.prefix(5))
    }
}
