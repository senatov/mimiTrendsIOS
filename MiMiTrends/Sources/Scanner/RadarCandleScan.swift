import Foundation

struct SymbolOutcome: Sendable {
    let symbol: String
    let received: Int
    let failure: String?
    var usable = false
    var rateLimited = false
    var rejectedSymbol: String?
    var unreadableSymbol: String?
    var skipped = false
    var missingVolume = false
    var recordedSignal = false
}

enum RadarCandleScan {
    static func load(symbol: String, yahoo: YahooRadarSource, barStore: MarketBarStore,
                     settings: RadarScanPreferences,
                     instrumentISIN: String? = nil, logNoSignal: Bool = false) async -> SymbolOutcome {
        do {
            let nowSeconds = Int64(Date().timeIntervalSince1970)
            let isGerman = MarketCandidateFilter.isGermanSymbol(symbol)

            // For German listings, check for fresh real-time Lang & Schwarz bars.
            // When available, they replace the 15-minute-delayed Yahoo feed.
            var lsBars: [MinuteBar] = []
            var hasFreshLS = false
            if isGerman {
                lsBars = (try? await barStore.loadRecentMinuteBars(
                    symbol: symbol,
                    fromEpochSeconds: nowSeconds - 600,
                    throughEpochSeconds: nowSeconds + 60,
                    limit: 15
                )) ?? []
                hasFreshLS = lsBars.last.map { nowSeconds - $0.minuteEpochSeconds <= 120 } ?? false
            }

            let history = try await yahoo.minuteHistory(symbol: symbol, includeExtendedHours: true)
            var bars = history.bars
            try Task.checkCancellation()

            // Merge L&S real-time bars; they take precedence over Yahoo for the
            // minutes they cover because Yahoo's German feed is delayed ~15 min.
            if hasFreshLS && !lsBars.isEmpty {
                let lsMinutes = Set(lsBars.map(\.minuteEpochSeconds))
                bars = bars.filter { !lsMinutes.contains($0.minuteEpochSeconds) } + lsBars
                bars.sort { $0.minuteEpochSeconds < $1.minuteEpochSeconds }
                AppDiagnostics.shared.record(.info, "Radar", "ls-bars-merged",
                    "symbol=\(symbol) lsBars=\(lsBars.count) totalBars=\(bars.count)")
            }

            // With fresh L&S real-time bars, evaluate at `now` without the
            // 15-minute Yahoo delay. Otherwise fall back to the delayed policy.
            let evaluationTime = hasFreshLS
                ? nowSeconds
                : RadarMarketDataPolicy.evaluationTime(symbol: symbol, now: nowSeconds)

            guard let last = bars.last, last.minuteEpochSeconds <= nowSeconds + 60,
                  last.minuteEpochSeconds >= evaluationTime - 600 else {
                RadarMarketDataPolicy.logStale(symbol: symbol, bars: bars, now: nowSeconds)
                return SymbolOutcome(symbol: symbol, received: bars.count, failure: nil, skipped: true)
            }
            let recent = bars.filter { $0.minuteEpochSeconds >= nowSeconds - MarketBarStore.retentionSeconds }
            let usable = recent.filter { $0.isValid && $0.minuteEpochSeconds >= evaluationTime - 300 }.count >= 2
            for start in stride(from: 0, to: recent.count, by: 360) {
                _ = try await barStore.upsertBatch(Array(recent[start..<min(start + 360, recent.count)]))
            }
            let signal = try await StatisticalCandleDetector.scan(symbol: symbol, bars: bars,
                now: nowSeconds, settings: settings, yahoo: yahoo,
                evaluationTimeOverride: hasFreshLS ? nowSeconds : nil)
            var recordedSignal = false
            if var signal {
                signal.instrumentISIN = instrumentISIN
                if let name = history.companyName {
                    await saveCompanyName(name, symbol: symbol, nowSeconds: nowSeconds)
                }
                let store = try MarketSignalStore(url: MarketSignalStore.defaultURL())
                if try await store.record(signal) {
                    recordedSignal = true
                    AppDiagnostics.shared.record(.info, "Radar", "candle-signal-recorded",
                        "symbol=\(symbol) event=\(signal.signalSource) window=\(signal.signalWindowLabel) move=\(signal.windowChangePercent) status=\(signal.dataStatus) eventMillis=\(signal.signalEpochMillis)")
                }
            }
            if logNoSignal, signal == nil {
                AppDiagnostics.shared.record(.info, "Radar", "candle-signal-not-confirmed",
                    "symbol=\(symbol) reason=\(usable ? "no-qualified-event" : "insufficient-price-history")")
            }
            RadarMarketDataPolicy.logAccepted(symbol: symbol, bars: bars, now: nowSeconds)
            return SymbolOutcome(symbol: symbol, received: bars.count, failure: nil,
                usable: usable, skipped: !usable, missingVolume: false,
                recordedSignal: recordedSignal)
        } catch RadarSourceError.rateLimited {
            return SymbolOutcome(symbol: symbol, received: 0,
                failure: "Yahoo temporarily limited requests (HTTP 429). Radar pauses scanning for 30 minutes.", rateLimited: true)
        } catch RadarSourceError.invalidSymbol {
            return SymbolOutcome(symbol: symbol, received: 0, failure: nil, rejectedSymbol: symbol, skipped: true)
        } catch {
            if Task.isCancelled { return SymbolOutcome(symbol: symbol, received: 0, failure: nil, skipped: true) }
            var message = MarketRadarErrorDescription.message(error, provider: "Yahoo (\(symbol))")
            var unreadable: String?
            if case RadarSourceError.invalidResponse = error {
                unreadable = symbol
                let resolution = await YahooSymbolDiagnosisService().diagnose(symbol: symbol)
                await YahooSymbolResolutionStore.shared.save(resolution)
                message += " Auto-check: \(resolution.summary)"
                AppDiagnostics.shared.record(.warning, "Yahoo", "symbol-auto-diagnosed",
                    "symbol=\(symbol) evidence=\(resolution.providerEvidence.joined(separator: " | ")) recheckAtMillis=\(resolution.retryAfterMillis)")
            }
            return SymbolOutcome(symbol: symbol, received: 0, failure: message, unreadableSymbol: unreadable)
        }
    }

    private static func saveCompanyName(_ name: String, symbol: String, nowSeconds: Int64) async {
        do {
            let store = try RadarCompanyMetadataStore(url: RadarCompanyMetadataStore.defaultURL())
            let cached = try await store.load(symbols: [symbol])[symbol]
            try await store.save(RadarCompanyMetadata(
                symbol: symbol, name: name,
                countryCode: cached?.countryCode ?? RadarCompanyMetadata.listingCountry(for: symbol),
                logoData: cached?.logoData, updatedAtMillis: nowSeconds * 1_000
            ))
        } catch {
            AppDiagnostics.shared.record(.warning, "Radar", "company-name-cache-failed",
                "symbol=\(symbol) error=\(String(describing: type(of: error)))")
        }
    }
}

/// Compare a completed event only with earlier observations of the same listing.
enum StatisticalCandleDetector {
    static let up = "Sharp candle up"
    static let down = "Sharp candle down"
    static let momentum = "Fast rise"
    static func qualifiesFastRise(_ change: Double, settings: RadarScanPreferences) -> Bool {
        settings.riseWindowMinutes >= 5 && change >= max(1.0, settings.risePercent)
    }

    static func qualifiesSharp(_ change: Double, rising: Bool, settings: RadarScanPreferences) -> Bool {
        rising ? change >= max(0.75, settings.risePercent) : change <= -max(0.75, settings.crashPercent)
    }

    static let trend = "Steady rise"
    static let priceStatus = "YAHOO_PRICE_ACTION"
    static let sources = Set([up, down, trend, momentum]).union(DirectionalChange.sources)

    static func scan(symbol: String, bars: [MinuteBar], now: Int64,
                     settings: RadarScanPreferences, yahoo: YahooRadarSource,
                     evaluationTimeOverride: Int64? = nil) async throws -> ScanResult? {
        // When real-time L&S bars are merged, the caller passes `now` as the
        // evaluation time to bypass the 15-minute Yahoo delay for German listings.
        let evaluation = evaluationTimeOverride ?? RadarMarketDataPolicy.evaluationTime(symbol: symbol, now: now)
        let market: RadarTradingMarket = MarketCandidateFilter.isGermanSymbol(symbol) ? .germany : .unitedStates
        let date = Date(timeIntervalSince1970: Double(evaluation))
        guard market.phase(at: date) == .regular, let open = market.regularOpen(at: date) else { return nil }
        let start = Int64(open.timeIntervalSince1970)
        let current = clean(bars, symbol: symbol, from: start, until: evaluation)
        guard let last = current.last, evaluation - last.minuteEpochSeconds <= 180 else { return nil }
        let sharp = current.suffix(3).contains { qualifiesBody($0, settings) }
        guard sharp || fastRise(current, settings) != nil ||
              !DirectionalChange.legs(current, settings: settings).isEmpty ||
              smoothCandidate(current, now: evaluation, settings: settings) != nil else { return nil }
        let prior = try await CandleReferenceCache.shared.load(symbol: symbol, before: start, yahoo: yahoo)
        try Task.checkCancellation()
        return detect(current: current, prior: prior, now: evaluation, observed: now, settings: settings)
    }

    static func clean(_ bars: [MinuteBar], symbol: String, from: Int64, until: Int64) -> [MinuteBar] {
        var seen = Set<Int64>()
        return bars.filter {
            $0.symbol == symbol && $0.isValid && $0.low > 0 &&
            $0.minuteEpochSeconds >= from && $0.minuteEpochSeconds + 60 <= until &&
            seen.insert($0.minuteEpochSeconds).inserted
        }.sorted { $0.minuteEpochSeconds < $1.minuteEpochSeconds }
    }

    private static func qualifiesBody(_ bar: MinuteBar, _ settings: RadarScanPreferences) -> Bool {
        let change = (bar.close / bar.open - 1) * 100
        return bar.close >= settings.minimumPrice &&
            bar.high > bar.low && abs(bar.close - bar.open) >= 0.65 * (bar.high - bar.low) &&
            qualifiesSharp(change, rising: change > 0, settings: settings)
    }

    // Six consecutive closes span five returns. Reject isolated jumps and choppy recoveries.
    private static func fastRise(_ bars: [MinuteBar], _ settings: RadarScanPreferences) -> MinuteBar? {
        let window = bars.suffix(6)
        guard window.count == 6, let first = window.first,
              let last = window.last, last.close >= settings.minimumPrice,
              qualifiesFastRise((last.close / first.close - 1) * 100, settings: settings) else { return nil }
        let gain = last.close - first.close
        var advances = 0
        var travel = 0.0
        for (a, b) in zip(window, window.dropFirst()) {
            let step = b.close - a.close
            guard b.minuteEpochSeconds - a.minuteEpochSeconds == 60, step <= gain * 0.5 else { return nil }
            if step > 0 { advances += 1 }
            travel += abs(step)
        }
        return advances >= 4 && window.allSatisfy({ $0.close <= last.close }) && gain >= 0.8 * travel ? first : nil
    }

    private static func smoothCandidate(_ bars: [MinuteBar], now: Int64,
                                        settings: RadarScanPreferences) -> ScanResult? {
        guard let last = bars.last else { return nil }
        var rules = settings.smoothRise
        rules.minimumTurnover = 0
        return SmoothRiseDetector.detect(symbol: last.symbol, bars: bars, nowEpochSeconds: now,
                                         settings: rules)
    }

    static func detect(current: [MinuteBar], prior: [MinuteBar], now: Int64, observed: Int64,
                       settings: RadarScanPreferences) -> ScanResult? {
        guard let last = current.last, (60...180).contains(now - last.minuteEpochSeconds) else { return nil }
        let status = priceStatus
        if let start = fastRise(current, settings) {
            let gain = (last.close / start.close - 1) * 100
            if let score = DirectionalChange.rank(prior + current.dropLast(6), minutes: 5, change: gain) {
                return MarketSignalFactory.make(symbol: last.symbol, bars: current, start: start, end: last,
                    eventBarCount: 6, changePercent: gain, source: momentum, displayPrice: last.close,
                    nowEpochSeconds: now, anomalyScore: score, dataStatus: status, observedAtEpochSeconds: observed)
            }
        }
        if let reversal = DirectionalChange.detect(current, prior: prior, now: now, observed: observed, settings: settings) {
            return reversal
        }
        for bar in current.suffix(3).reversed() where now - bar.minuteEpochSeconds <= 180 {
            guard qualifiesBody(bar, settings) else { continue }
            let change = bar.close / bar.open - 1
            let midpoint = (bar.close + bar.open) / 2
            guard change > 0 ? last.close >= midpoint : last.close <= midpoint else { continue }
            let sample = (prior + current.prefix { $0.minuteEpochSeconds < bar.minuteEpochSeconds }).suffix(1_200)
            guard sample.count >= 200 else { continue }
            let extremes = sample.filter { abs($0.close / $0.open - 1) >= abs(change) }.count
            let tail = Double(extremes + 1) / Double(sample.count + 1)
            guard tail <= 0.02 else { continue }
            let volumes = sample.filter { $0.volumeStatus == .reported }.map(\.volume).sorted()
            let ratio = bar.volumeStatus == .reported && !volumes.isEmpty ? bar.volume / volumes[volumes.count / 2] : nil
            return MarketSignalFactory.make(symbol: bar.symbol, bars: current, start: bar, end: bar,
                eventBarCount: 1, changePercent: change * 100, source: change > 0 ? up : down,
                displayPrice: bar.close, nowEpochSeconds: now, anomalyScore: 100 * (1 - tail),
                referencePrice: bar.open, relativeVolume: ratio,
                bodyRatio: abs(bar.close - bar.open) / (bar.high - bar.low),
                dataStatus: status, observedAtEpochSeconds: observed)
        }
        guard let candidate = smoothCandidate(current, now: now, settings: settings),
              let start = candidate.anchorCandle else { return nil }
        let event = current.filter { $0.minuteEpochSeconds >= start.minuteEpochSeconds }
        let baseline = prior + current.prefix { $0.minuteEpochSeconds < start.minuteEpochSeconds }
        guard steady(event: event, baseline: Array(baseline.suffix(1_200))) else { return nil }
        return MarketSignalFactory.make(symbol: last.symbol, bars: current, start: start, end: last,
            eventBarCount: event.count, changePercent: candidate.windowChangePercent, source: trend,
            displayPrice: last.close, nowEpochSeconds: now, anomalyScore: candidate.anomalyScore,
            dataStatus: status, observedAtEpochSeconds: observed)
    }

    /// Non-overlapping five-minute returns avoid counting overnight gaps as intraday volatility.
    static func steady(event: [MinuteBar], baseline: [MinuteBar]) -> Bool {
        let history = blockReturns(baseline)
        let moves = blockReturns(event)
        guard let first = event.first, let last = event.last, history.count >= 40, moves.count >= 6,
              moves.count * 300 >= Int(last.minuteEpochSeconds - first.minuteEpochSeconds) * 4 / 5 else { return false }
        let noise = (history.reduce(0.0) { $0 + $1 * $1 } / Double(history.count)).squareRoot()
        let gain = log(last.close / first.close)
        guard gain > 0, gain >= 2.5 * noise * Double(moves.count).squareRoot(),
              moves.filter({ $0 > 0 }).count * 3 >= 2 * moves.count,
              moves.allSatisfy({ $0 <= gain * 0.35 }) else { return false }
        let half = moves.count / 2
        return moves.prefix(half).reduce(0, +) >= gain * 0.2 && moves.dropFirst(half).reduce(0, +) >= gain * 0.2
    }

    private static func blockReturns(_ bars: [MinuteBar]) -> [Double] {
        guard var anchor = bars.first else { return [] }
        var result: [Double] = []
        for bar in bars.dropFirst() {
            let duration = bar.minuteEpochSeconds - anchor.minuteEpochSeconds
            if duration == 300 { result.append(log(bar.close / anchor.close)) }
            if duration >= 300 { anchor = bar }
        }
        return result
    }
}

private actor CandleReferenceCache {
    static let shared = CandleReferenceCache()
    private var entries: [String: (opening: Int64, bars: [MinuteBar])] = [:]

    func load(symbol: String, before opening: Int64, yahoo: YahooRadarSource) async throws -> [MinuteBar] {
        if let entry = entries[symbol], entry.opening == opening { return entry.bars }
        do {
            let history = try await yahoo.regularMinuteHistory(symbol: symbol)
            let bars = StatisticalCandleDetector.clean(history, symbol: symbol,
                from: opening - 10 * 86_400, until: opening)
            let sample = Array(bars.suffix(1_200))
            if entries.count >= 128, let key = entries.keys.first { entries.removeValue(forKey: key) }
            if !sample.isEmpty { entries[symbol] = (opening, sample) }
            return sample
        } catch RadarSourceError.rateLimited {
            throw RadarSourceError.rateLimited
        } catch {
            AppDiagnostics.shared.record(.warning, "Radar", "reference-history-unavailable", "symbol=\(symbol)")
            return []
        }
    }
}
