import Foundation

enum RadarSignalSelection {
    static func shortlist(confirmed: [ScanResult], watch: [ScanResult], quotes: [ScanResult],
                          limit: Int, identities: [String: String]) -> [ScanResult] {
        let capacity = min(15, max(3, limit))
        var seen = Set<String>()
        var result: [ScanResult] = []
        // Keep live observations ahead of delayed Xetra watches, regardless of arrival order.
        let fresh = watch.filter { $0.isSavedWatch != true }
        let live = fresh.filter { !MarketCandidateFilter.isGermanSymbol($0.symbol) }
        let delayed = fresh.filter { MarketCandidateFilter.isGermanSymbol($0.symbol) }
        let saved = watch.filter { $0.isSavedWatch == true }
        func score(_ row: ScanResult) -> Double {
            row.dataStatus == "QUOTE_NO_VOLUME" ? abs(row.windowChangePercent) : row.anomalyScore
        }
        let ranked = (live + quotes).sorted {
            if score($0) == score($1) { return $0.symbol < $1.symbol }
            return score($0) > score($1)
        }
        for row in confirmed + ranked + delayed + saved {
            if result.count >= capacity || (RadarWatchCandidates.isWatch(row) && result.count >= 3) { break }
            if seen.insert(instrumentKey(row, identities: identities)).inserted { result.append(row) }
        }
        return result
    }

    static func hasVerifiedOrigin(_ signal: ScanResult, currentSymbols: Set<String>) -> Bool {
        currentSymbols.contains(signal.symbol) ||
            signal.dataStatus == StatisticalCandleDetector.priceStatus ||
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

    static func instrumentKey(_ signal: ScanResult, identities: [String: String]) -> String {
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
        let validatedYahoo = signal.dataStatus == StatisticalCandleDetector.priceStatus || signal.dataStatus == YahooCandleSignalPipeline.volumeValidatedStatus ||
            signal.dataStatus == YahooCandleSignalPipeline.delayedVolumeValidatedStatus
        if signal.dataStatus == YahooCandleSignalPipeline.preMarketPriceStatus {
            return signal.signalSource == "Pre-market price move" &&
                (Int(signal.signalWindowLabel.prefix { $0.isNumber }) ?? 0) <= 5
        }
        guard validatedYahoo || !(requiresVolume || signal.dataStatus.hasPrefix("YAHOO_CANDLES")) else { return false }
        let minutes = Int(signal.signalWindowLabel.prefix { $0.isNumber }) ?? Int.max
        if StatisticalCandleDetector.sources.contains(signal.signalSource) {
            guard validatedYahoo, signal.price >= preferences.minimumPrice else { return false }
            if DirectionalChange.sources.contains(signal.signalSource) {
                let up = signal.signalSource == DirectionalChange.rebound
                return minutes >= 1 && minutes <= (up ? preferences.riseWindowMinutes : preferences.crashWindowMinutes)
                    && (up ? signal.windowChangePercent >= preferences.risePercent : signal.windowChangePercent <= -preferences.crashPercent)
            }
            if signal.signalSource == StatisticalCandleDetector.trend {
                return (preferences.sustainedMoveWindowMinutes...preferences.sustainedMoveWindowMinutes + 1).contains(minutes)
                    && signal.windowChangePercent >= preferences.sustainedMovePercent
            }
            if signal.signalSource == StatisticalCandleDetector.momentum {
                return minutes == 5 && StatisticalCandleDetector.qualifiesFastRise(
                    signal.windowChangePercent, settings: preferences)
            }
            return minutes == 1 && StatisticalCandleDetector.qualifiesSharp(
                signal.windowChangePercent, rising: signal.signalSource == StatisticalCandleDetector.up,
                settings: preferences)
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

enum RadarWatchCandidates {
    static let source = "Watch candidate"
    static let dataStatus = "RADAR_WATCH"

    static func isWatch(_ signal: ScanResult) -> Bool {
        signal.dataStatus == dataStatus || signal.dataStatus == "QUOTE_NO_VOLUME"
    }

    // Retain a small, separate watch snapshot. Never write these rows to signal history.
    static func withSavedWatches(_ fresh: [ScanResult], now: Date, minimumPrice: Double,
                                 identities: [String: String], defaults: UserDefaults = .standard) -> [ScanResult] {
        let key = "radar.watchSnapshot.v1"
        let data = defaults.data(forKey: key)
        let previous = data.flatMap { try? JSONDecoder().decode([ScanResult].self, from: $0) } ?? []
        let nowMillis = Int64(now.timeIntervalSince1970 * 1_000)
        var seen = Set<String>()
        var snapshot: [ScanResult] = []
        func eligible(_ row: ScanResult) -> Bool {
            row.dataStatus == dataStatus && row.price >= minimumPrice &&
                (0...604_800_000).contains(nowMillis - row.signalEpochMillis)
        }
        let currentRows = fresh.filter(eligible)
        for var row in currentRows + previous.filter(eligible) {
            guard seen.insert(row.symbol).inserted else { continue }
            row.instrumentISIN = identities[row.symbol] ?? row.instrumentISIN
            row.isSavedWatch = true
            snapshot.append(row)
            if snapshot.count == 15 { break }
        }
        if snapshot != previous, let encoded = try? JSONEncoder().encode(snapshot) {
            defaults.set(encoded, forKey: key)
        }
        let current = Set(currentRows.map(\.symbol))
        return currentRows + snapshot.filter { !current.contains($0.symbol) }
    }

    static func load(symbols: Set<String>, now: Date, settings: RadarScanPreferences) async -> [ScanResult] {
        guard !symbols.isEmpty, let store = try? MarketBarStore(url: MarketBarStore.defaultURL()) else { return [] }
        let seconds = Int64(now.timeIntervalSince1970)
        var bars: [String: [MinuteBar]] = [:]
        for symbol in symbols {
            if Task.isCancelled { return [] }
            let evaluation = RadarMarketDataPolicy.evaluationTime(symbol: symbol, now: seconds)
            bars[symbol] = try? await store.loadRecentMinuteBars(symbol: symbol,
                fromEpochSeconds: evaluation - 900, throughEpochSeconds: evaluation - 60, limit: 15)
        }
        return select(barsBySymbol: bars, now: now, settings: settings)
    }

    static func select(barsBySymbol: [String: [MinuteBar]], now: Date,
                       settings: RadarScanPreferences) -> [ScanResult] {
        let seconds = Int64(now.timeIntervalSince1970)
        return barsBySymbol.compactMap { symbol, rows -> ScanResult? in
            let evaluation = RadarMarketDataPolicy.evaluationTime(symbol: symbol, now: seconds)
            let market: RadarTradingMarket = MarketCandidateFilter.isGermanSymbol(symbol) ? .germany : .unitedStates
            let date = Date(timeIntervalSince1970: Double(evaluation))
            guard let opening = market.sessionStart(at: date) else { return nil }
            let bars = rows.filter {
                $0.symbol == symbol && $0.isValid && $0.minuteEpochSeconds >= Int64(opening.timeIntervalSince1970)
                    && $0.minuteEpochSeconds + 60 <= evaluation
            }.sorted { $0.minuteEpochSeconds < $1.minuteEpochSeconds }
            guard let end = bars.last, end.close >= settings.minimumPrice,
                  evaluation - end.minuteEpochSeconds <= 300 else { return nil }
            let window = bars.filter { $0.minuteEpochSeconds >= end.minuteEpochSeconds - 300 }
            guard let start = window.first, end.minuteEpochSeconds - start.minuteEpochSeconds >= 180,
                  !zip(window, window.dropFirst()).contains(where: { $1.minuteEpochSeconds - $0.minuteEpochSeconds > 120 })
            else { return nil }
            let change = (end.close / start.close - 1) * 100
            guard abs(change) > 0.0001 else { return nil }
            // Prefer directional moves to round trips of the same size.
            let distance = zip(window, window.dropFirst()).reduce(0.0) { $0 + abs($1.1.close - $1.0.close) }
            let efficiency = abs(end.close - start.close) / distance
            let score = abs(change) * (0.5 + efficiency * 0.5)
            return MarketSignalFactory.make(symbol: symbol, bars: bars, start: start, end: end,
                eventBarCount: window.count, changePercent: change, source: source,
                displayPrice: end.close, nowEpochSeconds: evaluation, anomalyScore: score,
                dataStatus: dataStatus, observedAtEpochSeconds: seconds)
        }.sorted {
            if $0.anomalyScore != $1.anomalyScore { return $0.anomalyScore > $1.anomalyScore }
            return $0.symbol < $1.symbol
        }
    }
}

struct RadarInsiderRows: Codable, Equatable {
    private struct Entry: Codable, Equatable {
        var row: ScanResult
        let filings: [EDGARInsiderFiling]
        let until: Date
        let hidden: Bool
    }

    private var entries: [String: Entry] = [:]
    static let key = "radar.insiderRows.v1"

    static func restore() -> Self {
        guard let data = UserDefaults.standard.data(forKey: key),
              let saved = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return saved
    }

    func filings(now: Date = .now) -> [String: [EDGARInsiderFiling]] {
        entries.filter { !$0.value.hidden && $0.value.until > now }.mapValues(\.filings)
    }

    mutating func observe(_ row: ScanResult, purchases: [EDGARInsiderFiling], now: Date = .now) {
        guard let newest = EDGARInsiderFiling.newest(purchases) else { return }
        let old = entries[row.symbol]
        if let old, old.until > now, let previous = EDGARInsiderFiling.newest(old.filings) {
            guard newest.acceptedAt >= previous.acceptedAt else { return }
            if old.hidden && (newest.id == previous.id || newest.acceptedAt <= previous.acceptedAt) { return }
            if newest.id == previous.id && newest.openInsiderCompany != nil && previous.openInsiderCompany == nil { return }
        }
        let until = newest.firstSeenAt.addingTimeInterval(7200)
        guard until > now else { return }
        let current = row.isDisclosure ? newest.disclosureRow : row
        entries[row.symbol] = Entry(row: current, filings: [newest], until: until, hidden: false)
    }

    mutating func hide(_ row: ScanResult, purchases: [EDGARInsiderFiling], now: Date = .now) {
        guard let accepted = purchases.map(\.acceptedAt).max() else { return }
        let until = max(now.addingTimeInterval(7200), accepted.addingTimeInterval(EDGARInsiderService.visibilityInterval))
        entries[row.symbol] = Entry(row: row, filings: purchases, until: until, hidden: true)
    }

    mutating func refresh(_ rows: [ScanResult], now: Date = .now) {
        entries = entries.filter { $0.value.until > now }
        for row in rows where entries[row.symbol]?.hidden == false && row.isSavedWatch != true && row.dataStatus != "MIDPOINT_JUMP" {
            entries[row.symbol]?.row = row
        }
    }

    func merge(_ rows: [ScanResult], identities: [String: String], now: Date = .now) -> [ScanResult] {
        let active = entries.values.filter { $0.until > now }
        func key(_ row: ScanResult) -> String { RadarSignalSelection.instrumentKey(row, identities: identities) }
        var instruments = Set<String>()
        let latest = active.sorted { lhs, rhs in
            let left = lhs.filings.first
            let right = rhs.filings.first
            if left?.acceptedAt != right?.acceptedAt {
                return (left?.acceptedAt ?? .distantPast) > (right?.acceptedAt ?? .distantPast)
            }
            if lhs.hidden != rhs.hidden { return lhs.hidden }
            return left?.openInsiderCompany == nil && right?.openInsiderCompany != nil
        }.filter { instruments.insert(key($0.row)).inserted }
        let hidden = Set(latest.filter(\.hidden).map { key($0.row) })
        let held = latest.filter { !$0.hidden }
        let reserved = Set(held.map { key($0.row) })
        let symbols = Set(held.map { $0.row.symbol })
        var seen = hidden
        var result = rows.filter { row in
            guard entries[row.symbol].map({ !$0.hidden || $0.until <= now }) ?? true,
                  !reserved.contains(key(row)) || symbols.contains(row.symbol) else { return false }
            return seen.insert(key(row)).inserted
        }
        for entry in held where !result.contains(where: { $0.symbol == entry.row.symbol }) &&
            seen.insert(key(entry.row)).inserted {
            var snapshot = entry.row
            if !snapshot.isDisclosure { snapshot.isSavedWatch = true }
            result.append(snapshot)
        }
        return result
    }
}
