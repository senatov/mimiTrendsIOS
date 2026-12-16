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
            let history = try await yahoo.minuteHistory(symbol: symbol, includeExtendedHours: true)
            let bars = history.bars
            try Task.checkCancellation()
            let nowSeconds = Int64(Date().timeIntervalSince1970)
            let evaluationTime = RadarMarketDataPolicy.evaluationTime(symbol: symbol, now: nowSeconds)
            guard let last = bars.last, last.minuteEpochSeconds <= nowSeconds + 60,
                  last.minuteEpochSeconds >= evaluationTime - 600 else {
                RadarMarketDataPolicy.logStale(symbol: symbol, bars: bars, now: nowSeconds)
                return SymbolOutcome(symbol: symbol, received: bars.count, failure: nil, skipped: true)
            }
            let recent = bars.filter { $0.minuteEpochSeconds >= nowSeconds - MarketBarStore.retentionSeconds }
            let preMarket = !MarketCandidateFilter.isGermanSymbol(symbol) &&
                RadarTradingMarket.unitedStates.phase(at: Date()) == .preMarket
            let usable = preMarket
                ? bars.filter { $0.isValid && $0.minuteEpochSeconds >= nowSeconds - 300 }.count >= 3
                : recent.filter { $0.isValid && $0.volumeStatus == .reported }.count >= 2
            for start in stride(from: 0, to: recent.count, by: 360) {
                _ = try await barStore.upsertBatch(Array(recent[start..<min(start + 360, recent.count)]))
            }
            let signal = try await StatisticalCandleDetector.scan(symbol: symbol, bars: bars,
                now: nowSeconds, settings: settings, yahoo: yahoo)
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
                    "symbol=\(symbol) reason=\(usable ? "no-qualified-event" : "insufficient-reported-volume")")
            }
            RadarMarketDataPolicy.logAccepted(symbol: symbol, bars: bars, now: nowSeconds)
            return SymbolOutcome(symbol: symbol, received: bars.count, failure: nil,
                usable: usable, skipped: !usable, missingVolume: !usable,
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
    static let trend = "Steady rise"
    static let sources: Set<String> = [up, down, trend]

    static func scan(symbol: String, bars: [MinuteBar], now: Int64,
                     settings: RadarScanPreferences, yahoo: YahooRadarSource) async throws -> ScanResult? {
        let evaluation = RadarMarketDataPolicy.evaluationTime(symbol: symbol, now: now)
        let market: RadarTradingMarket = MarketCandidateFilter.isGermanSymbol(symbol) ? .germany : .unitedStates
        let date = Date(timeIntervalSince1970: Double(evaluation))
        guard market.phase(at: date) == .regular, let open = market.regularOpen(at: date) else { return nil }
        let start = Int64(open.timeIntervalSince1970)
        let current = clean(bars, symbol: symbol, from: start, until: evaluation)
        guard let last = current.last, evaluation - last.minuteEpochSeconds <= 180 else { return nil }
        let sharp = current.suffix(3).contains { qualifiesBody($0, settings) }
        guard sharp || smoothCandidate(current, now: evaluation, settings: settings) != nil else { return nil }
        let prior = try await CandleReferenceCache.shared.load(symbol: symbol, before: start, yahoo: yahoo)
        try Task.checkCancellation()
        return detect(current: current, prior: prior, now: evaluation, observed: now, settings: settings)
    }

    static func clean(_ bars: [MinuteBar], symbol: String, from: Int64, until: Int64) -> [MinuteBar] {
        var seen = Set<Int64>()
        return bars.filter {
            $0.symbol == symbol && $0.isValid && $0.low > 0 && $0.volumeStatus == .reported &&
            $0.minuteEpochSeconds >= from && $0.minuteEpochSeconds + 60 <= until &&
            seen.insert($0.minuteEpochSeconds).inserted
        }.sorted { $0.minuteEpochSeconds < $1.minuteEpochSeconds }
    }

    private static func qualifiesBody(_ bar: MinuteBar, _ settings: RadarScanPreferences) -> Bool {
        let change = (bar.close / bar.open - 1) * 100
        return bar.close >= settings.minimumPrice &&
            bar.high > bar.low && abs(bar.close - bar.open) >= 0.65 * (bar.high - bar.low) &&
            (change >= settings.risePercent || change <= -settings.crashPercent)
    }

    private static func smoothCandidate(_ bars: [MinuteBar], now: Int64,
                                        settings: RadarScanPreferences) -> ScanResult? {
        guard let last = bars.last else { return nil }
        return SmoothRiseDetector.detect(symbol: last.symbol, bars: bars, nowEpochSeconds: now,
                                         settings: settings.smoothRise)
    }

    static func detect(current: [MinuteBar], prior: [MinuteBar], now: Int64, observed: Int64,
                       settings: RadarScanPreferences) -> ScanResult? {
        guard let last = current.last, (60...180).contains(now - last.minuteEpochSeconds) else { return nil }
        let status = MarketCandidateFilter.isGermanSymbol(last.symbol)
            ? YahooCandleSignalPipeline.delayedVolumeValidatedStatus : YahooCandleSignalPipeline.volumeValidatedStatus
        for bar in current.suffix(3).reversed() where now - bar.minuteEpochSeconds <= 180 {
            guard qualifiesBody(bar, settings) else { continue }
            let turnover = current.lazy.filter {
                $0.minuteEpochSeconds <= bar.minuteEpochSeconds && $0.minuteEpochSeconds > bar.minuteEpochSeconds - 1_800
            }.reduce(0.0) { $0 + $1.close * $1.volume }
            guard turnover >= settings.minimumTurnover else { continue }
            let change = bar.close / bar.open - 1
            let midpoint = (bar.close + bar.open) / 2
            guard change > 0 ? last.close >= midpoint : last.close <= midpoint else { continue }
            let sample = (prior + current.prefix { $0.minuteEpochSeconds < bar.minuteEpochSeconds }).suffix(1_200)
            guard sample.count >= 200 else { continue }
            let extremes = sample.filter { abs($0.close / $0.open - 1) >= abs(change) }.count
            let tail = Double(extremes + 1) / Double(sample.count + 1)
            let medianVolume = sample.map(\.volume).sorted()[sample.count / 2]
            guard tail <= 0.02, bar.volume >= 1.25 * medianVolume else { continue }
            return MarketSignalFactory.make(symbol: bar.symbol, bars: current, start: bar, end: bar,
                eventBarCount: 1, changePercent: change * 100, source: change > 0 ? up : down,
                displayPrice: bar.close, nowEpochSeconds: now, anomalyScore: 100 * (1 - tail),
                referencePrice: bar.open, relativeVolume: bar.volume / medianVolume,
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
