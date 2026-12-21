import Foundation
import XCTest
@testable import MiMiTrends

final class YahooCandleSignalPipelineTests: XCTestCase {
    private let now: Int64 = 1_794_331_200 // 2026-11-10 17:20 UTC

    func testPreMarketPriceMoveIsVisibleWithoutClaimingVolume() throws {
        let now = Int64(ISO8601DateFormatter().date(from: "2026-11-16T13:00:00Z")!.timeIntervalSince1970)
        let bars = (0..<6).map { index in
            let price = 100.0 - Double(index) * 0.5
            return MinuteBar(symbol: "AAPL", minuteEpochSeconds: now - 360 + Int64(index) * 60,
                open: price, high: price, low: price, close: price, volume: 0, volumeStatus: .zero)
        }
        let signal = try XCTUnwrap(YahooCandleSignalPipeline.detect(symbol: "AAPL", bars: bars,
            nowEpochSeconds: now, settings: RadarScanPreferences(), volumeValidated: true))
        XCTAssertEqual(signal.dataStatus, YahooCandleSignalPipeline.preMarketPriceStatus)
        XCTAssertEqual(signal.windowVolume, 0)
        XCTAssertEqual(RadarSignalSelection.displayHistory([signal], since: 0, limit: 1,
            nowMillis: now * 1_000).count, 1)
        XCTAssertNil(YahooCandleSignalPipeline.detect(symbol: "AAPL", bars: Array(bars.dropLast(3)) + [bars.last!],
            nowEpochSeconds: now, settings: RadarScanPreferences(), volumeValidated: true))
    }

    func testChartCompanyNameReplacesTickerOnlyCandidateAndCache() {
        let name = YahooRadarSource.companyName(in: [
            "symbol": "CIFR", "longName": "Cipher Digital Inc.", "shortName": "CIFR"
        ], symbol: "CIFR")
        XCTAssertEqual(name, "Cipher Digital Inc.")
        XCTAssertEqual(RadarCompanyMetadataService.preferredName(
            symbol: "CIFR", candidate: "CIFR", cached: name), "Cipher Digital Inc.")
        XCTAssertEqual(RadarCompanyMetadataService.preferredName(
            symbol: "CIFR", candidate: "CIFR", cached: "CIFR"), "CIFR")
    }

    func testMissingLogoUsesIncompleteCacheLifetimeBeforeRetrying() {
        let cached = RadarCompanyMetadata(symbol: "AIXA.DE", name: "AIXTRON SE",
                                          countryCode: nil, logoData: nil, updatedAtMillis: 1_000)
        XCTAssertFalse(RadarCompanyMetadataService.needsRefresh(
            cached, preferredName: "AIXTRON SE", nowMillis: 1_000 + 60_000))
        XCTAssertTrue(RadarCompanyMetadataService.needsRefresh(
            cached, preferredName: "AIXTRON SE", nowMillis: 1_000 + 16 * 60_000))
        XCTAssertTrue(RadarCompanyMetadataService.needsRefresh(
            cached, preferredName: "AIXTRON AG", nowMillis: 1_000 + 60_000))
    }

    func testLegacyYahooAPIHostsMigrateWithoutReplacingCustomRanking() {
        let suite = "YahooEndpoints-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("https://query1.finance.yahoo.com/", forKey: "provider.endpoint.yahooPrimary.v1")
        defaults.set("https://finance.yahoo.com/markets/stocks/trending/", forKey: "provider.endpoint.yahooAlternate.v1")
        XCTAssertEqual(ProviderEndpointStore.url(for: .yahooPrimary, defaults: defaults).absoluteString,
                       ProviderEndpoint.yahooPrimary.defaultURL)
        XCTAssertEqual(ProviderEndpointStore.url(for: .yahooAlternate, defaults: defaults).absoluteString,
                       "https://finance.yahoo.com/markets/stocks/trending/")
    }

    func testYahooRankingPagesSupplyDeduplicatedSupportedSymbols() {
        let html = """
        <table><tr><td><a href="/quote/NVDA/">NVDA</a></td></tr>
        <tr><td><a href='https://finance.yahoo.com/quote/BRK-B/'>Berkshire Hathaway</a></td></tr>
        <tr><td><a href="/quote/NVDA/">NVIDIA</a></td></tr>
        <tr><td><a href="/quote/BTC-USD/">Bitcoin</a></td></tr></table>
        """
        let candidates = YahooRankingPageSource.candidates(in: html)
        XCTAssertEqual(candidates.map(\.symbol), ["NVDA", "BRK-B"])
    }

    func testCompletedDropCreatesVolumeBackedSignalButIsExcludedFromLiveDisplay() throws {
        let bars = history(symbol: "NVDA", end: now - 60, dropping: true)
        let signal = try XCTUnwrap(YahooCandleSignalPipeline.detect(symbol: "NVDA", bars: bars,
            nowEpochSeconds: now, settings: RadarScanPreferences()))
        XCTAssertEqual(signal.signalSource, "Rapid crash")
        XCTAssertEqual(signal.dataStatus, YahooCandleSignalPipeline.currentStatus)
        XCTAssertGreaterThan(signal.windowVolume, 0)
        XCTAssertEqual(signal.signalEpochMillis, (now - 60) * 1_000)
        let display = RadarSignalSelection.displayHistory([signal], since: 0, limit: 10)
        XCTAssertTrue(display.isEmpty)
        let validated = try XCTUnwrap(YahooCandleSignalPipeline.detect(symbol: "NVDA", bars: bars,
            nowEpochSeconds: now, settings: RadarScanPreferences(), volumeValidated: true))
        XCTAssertEqual(validated.dataStatus, YahooCandleSignalPipeline.volumeValidatedStatus)
        XCTAssertEqual(RadarSignalSelection.displayHistory([validated], since: 0, limit: 10).count, 1)
    }

    func testVolumeValidationRejectsGappedOrMissingRecentCandles() {
        let bars = history(symbol: "NVDA", end: now - 60, dropping: true)
        let missing = bars.enumerated().map { index, bar in
            MinuteBar(symbol: bar.symbol, minuteEpochSeconds: bar.minuteEpochSeconds,
                open: bar.open, high: bar.high, low: bar.low, close: bar.close,
                volume: index == bars.count - 2 ? 0 : bar.volume,
                volumeStatus: index == bars.count - 2 ? .missing : .reported)
        }
        XCTAssertNil(YahooCandleSignalPipeline.detect(symbol: "NVDA", bars: missing,
            nowEpochSeconds: now, settings: RadarScanPreferences(), volumeValidated: true))
        let gapped = Array(bars.dropLast(3)) + [bars.last!]
        XCTAssertNil(YahooCandleSignalPipeline.detect(symbol: "NVDA", bars: gapped,
            nowEpochSeconds: now, settings: RadarScanPreferences(), volumeValidated: true))
    }

    func testUSOpeningDropUsesPremarketPriceAndTwoReportedOpeningBars() throws {
        let opening = Int64(ISO8601DateFormatter().date(
            from: "2026-11-16T14:30:00Z")!.timeIntervalSince1970)
        let prices: [(Double, Double)] = [
            (357.49, 0), (357.5545, 0), (356.73, 0), (357.37, 0), (357.06, 0),
            (355.81, 4_262_241), (354.085, 253_435), (354.39, 235_918),
            (355.22, 125_831)
        ]
        let bars = prices.enumerated().map { index, value in
            MinuteBar(symbol: "AAPL", minuteEpochSeconds: opening - 300 + Int64(index) * 60,
                open: value.0, high: value.0, low: value.0, close: value.0,
                volume: value.1, volumeStatus: value.1 > 0 ? .reported : .zero)
        }
        let first = try XCTUnwrap(YahooCandleSignalPipeline.detect(symbol: "AAPL", bars: bars,
            nowEpochSeconds: opening + 125, settings: RadarScanPreferences(), volumeValidated: true))
        XCTAssertEqual(first.signalSource, "Rapid crash")
        XCTAssertEqual(first.signalEpochMillis, (opening + 60) * 1_000)
        XCTAssertLessThan(first.windowChangePercent, -0.8)
        var shorterWindow = RadarScanPreferences()
        shorterWindow.crashWindowMinutes = 4
        let configured = try XCTUnwrap(YahooCandleSignalPipeline.detect(symbol: "AAPL", bars: bars,
            nowEpochSeconds: opening + 125, settings: shorterWindow, volumeValidated: true))
        XCTAssertLessThanOrEqual(Int(configured.signalWindowLabel.dropLast())!, 4)
        XCTAssertEqual(RadarSignalSelection.displayHistory([configured], since: 0, limit: 10,
            preferences: shorterWindow).count, 1)
        var missingOpeningVolume = bars
        let openingBar = missingOpeningVolume[5]
        missingOpeningVolume[5] = MinuteBar(symbol: "AAPL",
            minuteEpochSeconds: openingBar.minuteEpochSeconds,
            open: openingBar.open, high: openingBar.high, low: openingBar.low,
            close: openingBar.close, volume: 0, volumeStatus: .missing)
        XCTAssertNil(YahooCandleSignalPipeline.detect(symbol: "AAPL", bars: missingOpeningVolume,
            nowEpochSeconds: opening + 125, settings: shorterWindow, volumeValidated: true))

        let caughtAfterRebound = try XCTUnwrap(YahooCandleSignalPipeline.detect(
            symbol: "AAPL", bars: bars, nowEpochSeconds: opening + 240,
            settings: RadarScanPreferences(), volumeValidated: true))
        XCTAssertEqual(caughtAfterRebound.signalEpochMillis, first.signalEpochMillis)
        XCTAssertEqual(caughtAfterRebound.signalAgeMinutes, 3)
        XCTAssertNil(YahooCandleSignalPipeline.detect(symbol: "AAPL", bars: bars,
            nowEpochSeconds: opening + 301, settings: RadarScanPreferences(), volumeValidated: true))
    }

    func testUnfinishedCandleCannotCreateSignal() {
        var bars = history(symbol: "NVDA", end: now - 60, dropping: false)
        bars.append(MinuteBar(symbol: "NVDA", minuteEpochSeconds: now,
                              open: 100, high: 100, low: 90, close: 90, volume: 100_000))
        XCTAssertNil(YahooCandleSignalPipeline.detect(symbol: "NVDA", bars: bars,
            nowEpochSeconds: now, settings: RadarScanPreferences()))
    }

    func testOldCandlesMissingVolumeAndRecoveredDropsDoNotTriggerCrash() {
        let stale = history(symbol: "NVDA", end: now - 600, dropping: true)
        XCTAssertNil(YahooCandleSignalPipeline.detect(symbol: "NVDA", bars: stale,
            nowEpochSeconds: now, settings: RadarScanPreferences()))
        let missing = history(symbol: "NVDA", end: now - 60, dropping: true).map {
            MinuteBar(symbol: $0.symbol, minuteEpochSeconds: $0.minuteEpochSeconds,
                      open: $0.open, high: $0.high, low: $0.low, close: $0.close,
                      volume: 0, volumeStatus: .missing)
        }
        XCTAssertNil(YahooCandleSignalPipeline.detect(symbol: "NVDA", bars: missing,
            nowEpochSeconds: now, settings: RadarScanPreferences()))
        let recovered = history(symbol: "NVDA", end: now - 60, dropping: true) + [
            MinuteBar(symbol: "NVDA", minuteEpochSeconds: now, open: 98, high: 100, low: 98, close: 100, volume: 10_000),
            MinuteBar(symbol: "NVDA", minuteEpochSeconds: now + 60, open: 100, high: 100, low: 100, close: 100, volume: 10_000)
        ]
        let signal = YahooCandleSignalPipeline.detect(symbol: "NVDA", bars: recovered,
            nowEpochSeconds: now + 120, settings: RadarScanPreferences())
        XCTAssertNotEqual(signal?.signalSource, "Rapid crash")
    }

    func testGermanDelayKeepsOriginalEventTimeAndMarketCloseSkipsDetection() throws {
        let actualNow = Int64(ISO8601DateFormatter().date(from: "2026-11-10T14:00:00Z")!.timeIntervalSince1970)
        let end = actualNow - 900 - 60
        let bars = history(symbol: "SAP.DE", end: end, dropping: true)
        let signal = try XCTUnwrap(YahooCandleSignalPipeline.detect(symbol: "SAP.DE", bars: bars,
            nowEpochSeconds: actualNow, settings: RadarScanPreferences()))
        XCTAssertEqual(signal.dataStatus, YahooCandleSignalPipeline.delayedStatus)
        XCTAssertEqual(signal.signalEpochMillis, end * 1_000)
        XCTAssertEqual(signal.signalAgeMinutes, 16)
        XCTAssertEqual(signal.scanEvaluatedAtMillis, actualNow * 1_000)
        let validated = try XCTUnwrap(YahooCandleSignalPipeline.detect(symbol: "SAP.DE", bars: bars,
            nowEpochSeconds: actualNow, settings: RadarScanPreferences(), volumeValidated: true))
        XCTAssertEqual(validated.dataStatus, YahooCandleSignalPipeline.delayedVolumeValidatedStatus)
        XCTAssertEqual(RadarSignalSelection.displayHistory([validated], since: 0, limit: 10).count, 1)
        let closed = Int64(ISO8601DateFormatter().date(from: "2026-11-10T18:00:00Z")!.timeIntervalSince1970)
        XCTAssertNil(YahooCandleSignalPipeline.detect(symbol: "SAP.DE", bars: bars,
            nowEpochSeconds: closed, settings: RadarScanPreferences()))
    }

    func testPoolFills255DeduplicatesAndExcludesClosedGermanMarket() {
        let us = (0..<300).map { "US\($0)" }
        let german = (0..<120).map { "DE\($0).DE" }
        let pool = RadarScanPool.symbols(baseline: ["US1", "DE1.DE"], yahoo: Array(us.prefix(100)),
            secondary: us, german: german, germanOpen: false, excluded: ["US2"])
        XCTAssertEqual(pool.count, 255)
        XCTAssertEqual(Set(pool).count, 255)
        XCTAssertFalse(pool.contains("US2"))
        XCTAssertFalse(pool.contains { $0.hasSuffix(".DE") })
        let mixed = RadarScanPool.symbols(baseline: [], yahoo: us, secondary: [], german: german, germanOpen: true)
        XCTAssertEqual(mixed.count, 255)
        XCTAssertTrue(mixed.contains("DE0.DE"))
        XCTAssertTrue(mixed.contains("US0"))
    }

    func testRecentSignalRemainsInPoolAfterRankingRotation() {
        let ranked = (0..<255).map { "US\($0)" }
        let pool = RadarScanPool.withRetainedSymbols(["AEM", "US0", "AEM"], ranked: ranked)
        XCTAssertEqual(pool.count, 255)
        XCTAssertEqual(Array(pool.prefix(3)), ["AEM", "US0", "US1"])
        XCTAssertEqual(Set(pool).count, 255)
        XCTAssertFalse(pool.contains("US254"))
    }

    func testShortDropsAndWatchlistEnterFullPoolAndReceivePriority() {
        let ranked = (0..<255).map { "US\($0)" }
        let pool = RadarScanPool.withRetainedSymbols(["AEM"], ranked: ranked,
                                                    watchlist: ["SAP.DE"], drops: ["LQDA", "LQDA"])
        XCTAssertEqual(pool.count, 255)
        XCTAssertEqual(Array(pool.prefix(3)), ["SAP.DE", "LQDA", "AEM"])
        let batch = MarketRadarScanner.candleBatch(pool, processed: Set(pool), prioritySymbol: nil,
            discoveryPriority: ["SAP.DE", "LQDA"], lastScannedAt: [:], now: Date())
        XCTAssertEqual(Array(batch.prefix(2)), ["SAP.DE", "LQDA"])
    }

    func testLiquidiaOpeningDropRemainsDetectableAfterPartialRebound() throws {
        let opening = Int64(try XCTUnwrap(ISO8601DateFormatter().date(
            from: "2026-11-25T14:30:00Z")).timeIntervalSince1970)
        let closes = [57.58, 56.81, 56.96, 56.25, 56.25, 56.04, 56.00, 55.55, 54.85, 55.17]
        let volumes = [21865.0, 3204, 519, 5823, 7218, 1689, 4321, 11592, 16637, 9090]
        let bars = closes.enumerated().map { index, close in
            MinuteBar(symbol: "LQDA", minuteEpochSeconds: opening + Int64(index) * 60,
                      open: close, high: close, low: close, close: close, volume: volumes[index])
        }
        let signal = try XCTUnwrap(YahooCandleSignalPipeline.detect(symbol: "LQDA", bars: bars,
            nowEpochSeconds: opening + 600, settings: RadarScanPreferences(), volumeValidated: true))
        XCTAssertEqual(signal.signalSource, "Rapid crash")
        XCTAssertEqual(signal.signalEpochMillis, (opening + 480) * 1_000)
    }

    func testBothMarketsSwitchIndependentlyAcrossHolidaysAndDST() {
        let formatter = ISO8601DateFormatter()
        func sessions(_ utc: String) -> RadarTradingSessions {
            RadarTradingSessions(at: formatter.date(from: utc)!)
        }

        let beforeGermanOpen = sessions("2026-11-11T07:45:00Z")
        XCTAssertEqual(beforeGermanOpen.german, .preMarket)
        XCTAssertTrue(beforeGermanOpen.germanOpeningSoon)
        XCTAssertEqual(beforeGermanOpen.us, .closed)

        let beforeUSOpen = sessions("2026-10-28T13:15:00Z")
        XCTAssertEqual(beforeUSOpen.german, .regular)
        XCTAssertEqual(beforeUSOpen.us, .preMarket)
        XCTAssertTrue(beforeUSOpen.usOpeningSoon)
        XCTAssertEqual(sessions("2026-10-28T13:30:00Z").us, .regular)

        let earlyUSClose = sessions("2026-11-27T18:00:00Z")
        XCTAssertEqual(earlyUSClose.german, .afterHours)
        XCTAssertEqual(earlyUSClose.us, .afterHours)
        XCTAssertEqual(sessions("2026-11-27T22:00:00Z").us, .closed)
        XCTAssertEqual(sessions("2026-11-26T16:00:00Z").us, .closed)
        XCTAssertEqual(sessions("2026-11-26T16:00:00Z").german, .regular)
        XCTAssertEqual(sessions("2026-04-06T14:00:00Z").german, .closed)
        XCTAssertEqual(sessions("2026-12-30T13:00:00Z").german, .closed)
        XCTAssertEqual(sessions("2026-11-28T15:00:00Z").us, .closed)
    }

    func testClosedUSMarketLeavesGermanCandidatesInScanPool() {
        let pool = RadarScanPool.symbols(baseline: ["NVDA", "SAP.DE"], yahoo: ["AAPL"],
            secondary: ["MSFT"], german: ["SAP.DE", "RHM.DE"], germanOpen: true, usOpen: false)
        XCTAssertEqual(pool, ["SAP.DE", "RHM.DE"])
    }

    private func history(symbol: String, end: Int64, dropping: Bool) -> [MinuteBar] {
        (0..<31).map { index in
            let close = dropping && index >= 29 ? 100 - Double(index - 28) : 100
            return MinuteBar(symbol: symbol, minuteEpochSeconds: end - Int64(30 - index) * 60,
                open: close, high: close + 0.1, low: close - 0.1, close: close, volume: 10_000)
        }
    }
}

final class StatisticalCandleTests: XCTestCase {
    private func bar(_ i: Int, open: Double = 100, close: Double = 100,
                     volume: Double = 10_000, wick: Double = 0.01) -> MinuteBar {
        MinuteBar(symbol: "AMD", minuteEpochSeconds: 1_800_000_000 + Int64(i * 60),
                  open: open, high: max(open, close) + wick, low: min(open, close) - wick,
                  close: close, volume: volume)
    }

    private func detect(_ current: [MinuteBar], _ prior: [MinuteBar]) -> ScanResult? {
        let now = (current.last?.minuteEpochSeconds ?? 0) + 60
        return StatisticalCandleDetector.detect(current: current, prior: prior, now: now,
                                                observed: now, settings: RadarScanPreferences())
    }

    func testSharpBodiesNeedHistoryButNotElevatedVolumeInBothDirections() throws {
        let prior = (-400 ..< -100).map { bar($0) }
        for close in [102.0, 98.0] {
            let candle = bar(0, close: close, volume: 20_000)
            let signal = try XCTUnwrap(detect([candle], prior))
            XCTAssertEqual(signal.signalSource, close > 100 ? "Sharp candle up" : "Sharp candle down")
            XCTAssertEqual(signal.signalPrice, 100)
            XCTAssertEqual(signal.relativeVolume, 2)
            XCTAssertEqual(signal.signalWindowLabel, "1m")
            XCTAssertNil(detect([candle], Array(prior.prefix(100))))
            XCTAssertNotNil(detect([bar(0, close: close)], prior))
            XCTAssertNil(detect([bar(0, close: close, volume: 20_000, wick: 4)], prior))
            XCTAssertNil(detect([candle, bar(1)], prior))
            XCTAssertNil(detect([candle], (-400 ..< -100).map { bar($0, close: 103) }))
            let shown = RadarSignalSelection.displayHistory([signal], since: 0, limit: 10,
                nowMillis: signal.signalEpochMillis + 60_000)
            XCTAssertEqual(shown.count, 1)
            XCTAssertTrue(RadarSignalSelection.displayHistory([signal], since: 0, limit: 10,
                nowMillis: signal.signalEpochMillis + 360_000).isEmpty)
        }
    }

    func testFrontlineRiseAndOrdinaryCorrection() throws {
        let prior = (-400 ..< -100).map { bar($0) }
        let prices = [47.913, 48.08, 48.22, 48.39, 48.465, 48.55]
        let rise = prices.enumerated().map { bar($0.offset, open: $0.element, close: $0.element) }
        let signal = try XCTUnwrap(detect(rise, prior))
        XCTAssertEqual(signal.signalSource, "Fast rise")
        XCTAssertEqual(signal.signalWindowLabel, "5m")
        XCTAssertEqual(signal.windowChangePercent, 1.33, accuracy: 0.01)
        XCTAssertEqual(RadarSignalSelection.displayHistory([signal], since: 0, limit: 10,
            nowMillis: signal.signalEpochMillis + 60_000).count, 1)
        XCTAssertNil(detect(rise + [bar(6, open: 48.59, close: 48.3931, wick: 0)], prior))
        XCTAssertNil(detect(rise, []))
        XCTAssertNil(detect(Array(rise.dropLast()) + [bar(6, open: 48.55, close: 48.55)], prior))
        XCTAssertNil(detect((0...5).map { bar($0, open: $0 < 3 ? 100 : 102, close: $0 < 3 ? 100 : 102) }, prior))
    }

    func testSteadyGrowthMustExceedPriorNoiseAndSpanBothHalves() {
        let quiet = (-400 ..< -100).map { bar($0, close: $0.isMultiple(of: 2) ? 100.01 : 100) }
        let noisy = (-400 ..< -100).map { bar($0, close: $0.isMultiple(of: 2) ? 101 : 100) }
        let rise = (0...120).map { i in
            let price = 100 + Double(i) * 0.015
            return bar(i, open: price - 0.015, close: price)
        }
        XCTAssertEqual(detect(rise, quiet)?.signalSource, "Steady rise")
        XCTAssertNil(detect(rise, noisy))
        XCTAssertNil(detect(rise, []))
        let jump = (0...120).map { bar($0, close: $0 < 60 ? 100 : 102) }
        XCTAssertFalse(StatisticalCandleDetector.steady(event: jump, baseline: quiet))
    }

    func testIncompleteAndDuplicateBarsCannotInflateSample() {
        let result = StatisticalCandleDetector.clean([bar(1), bar(0), bar(0), bar(2)], symbol: "AMD",
            from: bar(0).minuteEpochSeconds, until: bar(2).minuteEpochSeconds)
        XCTAssertEqual(result, [bar(0), bar(1)])
    }
}

extension StatisticalCandleTests {
    func testReversalWithoutVolumeAndMissingYahooArray() throws {
        let quote = ["open": [99, 98, 98.6], "high": [100, 98.6, 99.3],
                     "low": [98, 98, 98.6], "close": [100, 98, 99.3]]
        let result: [String: Any] = ["meta": ["currency": "USD"], "timestamp": [1800000000, 1800000060, 1800000120],
                                     "indicators": ["quote": [quote]]]
        let rows = try YahooRadarSource.decodeBars(["chart": ["result": [result]]], symbol: "AMD")
        XCTAssertEqual(rows.count, 3)
        XCTAssertTrue(rows.allSatisfy { $0.volumeStatus == .missing })
        let prior = (-400 ..< -100).map { bar($0) }
        let signal = try XCTUnwrap(detect(rows, prior))
        XCTAssertEqual(signal.signalSource, DirectionalChange.rebound)
        XCTAssertEqual(signal.signalWindowLabel, "1m")
        XCTAssertEqual(signal.signalPrice, 98)
        XCTAssertEqual(RadarSignalSelection.displayHistory([signal], since: 0, limit: 3,
            nowMillis: signal.signalEpochMillis + 60_000).count, 1)
        let pullback = try XCTUnwrap(detect([bar(0), bar(1, close: 102), bar(2, close: 101.6),
                                            bar(3, close: 100.9)], prior))
        XCTAssertEqual(pullback.signalSource, DirectionalChange.pullback)
        XCTAssertEqual(pullback.signalWindowLabel, "2m")
        XCTAssertTrue(DirectionalChange.legs(Array(rows.prefix(2)), settings: .init()).isEmpty)
        XCTAssertTrue(DirectionalChange.legs([bar(0), bar(1, close: 98), bar(2, close: 98.4)], settings: .init()).isEmpty)
        XCTAssertTrue(DirectionalChange.legs([bar(0), bar(1, close: 98), bar(3, close: 99.5)], settings: .init()).isEmpty)
    }

    func testQuoteJumpUsesOnlySameVenueHistory() {
        var history = QuoteJumpHistory()
        func record(_ index: Int, _ price: Double, _ venue: String) -> ScanResult? {
            history.record(RadarMidpoint(source: venue, price: price, time: Date(timeIntervalSince1970: Double(index * 20))),
                           isin: "US4581401001", symbol: "INTC", settings: .init())
        }
        for i in 0...12 { XCTAssertNil(record(i, 100, "L&S")) }
        XCTAssertNil(record(13, 101, "SC"))
        XCTAssertEqual(record(13, 101, "L&S")?.signalWindowLabel, "20s")
        XCTAssertNil(record(20, 105, "L&S"))
    }
}
