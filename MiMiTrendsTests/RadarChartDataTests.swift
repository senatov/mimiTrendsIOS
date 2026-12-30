import XCTest
@testable import MiMiTrends

final class RadarChartDataTests: XCTestCase {
    @MainActor
    func testChartLinkHandlesBackgroundCompletion() async {
        for expected in [true, false] {
            let accepted = await RadarChartLink.open { completion in
                DispatchQueue.global().async { completion(expected) }
            }
            MainActor.assertIsolated()
            XCTAssertEqual(accepted, expected)
        }
    }

    func testEMAUsesDesktopSeedAndSmoothing() {
        let bars = [10.0, 12.0, 14.0].enumerated().map { index, close in
            bar(minute: Int64(index + 1), close: close)
        }
        let data = RadarChartData(allBars: bars, range: .latest, nowEpochSeconds: 10_000)

        for (actual, expected) in zip(data.fastEMA.map(\.value), [10, 10.4, 11.12]) {
            XCTAssertEqual(actual, expected, accuracy: 0.0001)
        }
        let slowExpected = [10, 10 + 2.0 / 11.0, 10 + 6.0 / 11.0 - 2.0 / 121.0]
        for (actual, expected) in zip(data.slowEMA.map(\.value), slowExpected) {
            XCTAssertEqual(actual, expected, accuracy: 0.0001)
        }
    }

    func testLatestShowsOnlySixtyBarsButEMAUsesEarlierHistory() {
        let bars = (1...80).map { bar(minute: Int64($0), close: Double($0)) }
        let data = RadarChartData(allBars: bars, range: .latest, nowEpochSeconds: 10_000)

        XCTAssertEqual(data.bars.count, 60)
        XCTAssertEqual(data.bars.first?.minuteEpochSeconds, 21 * 60)
        XCTAssertEqual(data.fastEMA.first?.minuteEpochSeconds, 21 * 60)
        XCTAssertGreaterThan(data.fastEMA.first?.value ?? 0, 1)

        let fullChart = RadarChartData(
            allBars: bars, range: .latest,
            nowEpochSeconds: 10_000, latestLimit: 360
        )
        XCTAssertEqual(fullChart.bars.count, 80)
    }

    func testRecentRangeAndGapSegments() {
        let bars = [bar(minute: 1, close: 10), bar(minute: 2, close: 12),
                    bar(minute: 5, close: 14)]
        let data = RadarChartData(allBars: bars, range: .oneHour, nowEpochSeconds: 5 * 60)

        XCTAssertEqual(data.bars.count, 3)
        XCTAssertEqual(data.fastEMA.map(\.segment), [0, 0, 1])

        let old = RadarChartData(allBars: bars, range: .oneHour, nowEpochSeconds: 100 * 60)
        XCTAssertTrue(old.bars.isEmpty)
        XCTAssertTrue(old.fastEMA.isEmpty)
    }

    func testThirtyMinuteRangeMatchesQuoteRetention() {
        XCTAssertEqual(RadarChartRange.thirtyMinutes.title, "30M")
        XCTAssertEqual(RadarChartRange.thirtyMinutes.seconds, 1_800)
        XCTAssertFalse(RadarChartRange.thirtyMinutes.usesDailyBars)
    }

    func testNearestBarSnapsCursorToActualCandle() {
        let bars = [bar(minute: 1, close: 10), bar(minute: 3, close: 12)]
        let selected = RadarChartData.nearestBar(
            to: Date(timeIntervalSince1970: 170), in: bars
        )

        XCTAssertEqual(selected?.minuteEpochSeconds, 180)
        XCTAssertNil(RadarChartData.nearestBar(to: Date(), in: []))
    }

    func testDailyEMAContinuesAcrossWeekend() {
        let friday: Int64 = 1_795_248_000
        let bars = [bar(minute: friday / 60, close: 10),
                    bar(minute: (friday + 3 * 86_400) / 60, close: 12)]
        let data = RadarChartData(
            allBars: bars, range: .oneWeek, nowEpochSeconds: friday + 3 * 86_400
        )
        XCTAssertEqual(data.bars.count, 2)
        XCTAssertEqual(data.fastEMA.map(\.segment), [0, 0])
        XCTAssertEqual(data.fastEMA.last?.value ?? 0, 10.4, accuracy: 0.0001)
    }

    func testTradingTimelineCompressesOvernightWithoutChangingEventTimes() throws {
        let bars = [bar(minute: 1, close: 10), bar(minute: 2, close: 11),
                    bar(minute: 1_442, close: 12)]
        let timeline = RadarChartTimeline(bars: bars)
        XCTAssertEqual(timeline.position(60), 0)
        XCTAssertEqual(timeline.position(120), 60)
        XCTAssertEqual(timeline.position(1_442 * 60), 120)
        XCTAssertEqual(timeline.bar(at: 120)?.minuteEpochSeconds, 1_442 * 60)
        XCTAssertEqual(timeline.position(90), 30)
        XCTAssertNil(RadarChartTimeline(bars: []).bar(at: 0))
        XCTAssertEqual(RadarChartTimeline(bars: [bars[0]]).position(120), 0)
    }

    func testTradePeriodRetainsHistoricalBarsOutsideRollingDay() {
        let old = bar(minute: 1, close: 10)
        let recent = bar(minute: 3_000, close: 12)
        let day = RadarChartData(allBars: [old, recent], range: .oneDay, nowEpochSeconds: 3_000 * 60)
        XCTAssertEqual(day.bars.map(\.minuteEpochSeconds), [recent.minuteEpochSeconds])
        let trades = RadarChartData(allBars: [old, recent], range: .trades, nowEpochSeconds: 3_000 * 60)
        XCTAssertEqual(trades.bars.map(\.minuteEpochSeconds), [old.minuteEpochSeconds, recent.minuteEpochSeconds])
        XCTAssertFalse(RadarChartRange.trades.usesDailyBars)
    }

    func testFocusRequiresDifferentVisibleBarsInEitherMode() {
        let bars = (1...100).map { bar(minute: Int64($0), close: 10) }
        for focused in [true, false] {
            let data = RadarChartData(allBars: bars, range: .oneHour, nowEpochSeconds: 6000,
                                      focusEpochSeconds: 6000, showingFocus: focused)
            XCTAssertTrue(data.canFocus)
            XCTAssertEqual(data.bars.count, focused ? 13 : 61)
            let same = RadarChartData(allBars: bars, range: .oneHour, nowEpochSeconds: 6000,
                                      focusEpochSeconds: 2700, showingFocus: focused)
            XCTAssertFalse(same.canFocus)
            XCTAssertEqual(same.bars.count, 61)
        }
    }

    func testTradeToggleUsesFocusedIntervalAndIncludesOpenPositions() {
        let bars = (1...100).map { bar(minute: Int64($0), close: 10) }
        let data = RadarChartData(allBars: bars, range: .oneHour, nowEpochSeconds: 6000,
                                  focusEpochSeconds: 6000)
        func position(_ entry: Int64, _ exit: Int64?) -> BrokerTradePosition {
            BrokerTradePosition(id: String(entry), symbol: "TEST", quantity: 1,
                                entryEpochSeconds: entry, entryPrice: 10, exitEpochSeconds: exit,
                                exitPrice: nil, profitAmount: nil, profitPercent: nil, currency: "EUR")
        }
        XCTAssertTrue(data.visibleTrades([position(3000, 4000), position(6001, nil)]).isEmpty)
        XCTAssertEqual(data.visibleTrades([position(3000, nil), position(6000, nil)]).count, 2)
    }

    func testHistoryFallbackChecksCoverageRatherThanOnlyLatestBar() {
        let now = 10_000 * 60
        let partial = (9_970...10_000).map { bar(minute: Int64($0), close: 10) }
        XCTAssertTrue(RadarChartHistory.needsHistory(
            partial, range: .oneDay, nowEpochSeconds: Int64(now)
        ))
        let boundaryOnly = [bar(minute: 9_940, close: 10)]
        XCTAssertTrue(RadarChartHistory.needsHistory(
            boundaryOnly, range: .oneHour, nowEpochSeconds: Int64(now)
        ))
        XCTAssertFalse(RadarChartHistory.needsHistory(
            partial, range: .thirtyMinutes, nowEpochSeconds: Int64(now)
        ))
        XCTAssertTrue(RadarChartHistory.needsHistory(
            partial, range: .oneHour, nowEpochSeconds: Int64(now)
        ))
        let covered = (8_560...10_000).map { bar(minute: Int64($0), close: 10) }
        XCTAssertFalse(RadarChartHistory.needsHistory(
            covered, range: .oneDay, nowEpochSeconds: Int64(now)
        ))
        XCTAssertTrue(RadarChartHistory.needsHistory(
            partial, range: .latest, nowEpochSeconds: Int64(now)
        ))
        XCTAssertFalse(RadarChartHistory.needsHistory(
            Array(covered.suffix(60)), range: .latest, nowEpochSeconds: Int64(now)
        ))
    }

    func testHistoryMergePrefersSavedRealtimeBarsAndSorts() {
        let historical = [bar(minute: 1, close: 10), bar(minute: 2, close: 20)]
        let saved = [bar(minute: 3, close: 30), bar(minute: 2, close: 99)]
        let merged = RadarChartHistory.merged(saved: saved, historical: historical)
        XCTAssertEqual(merged.map(\.minuteEpochSeconds), [60, 120, 180])
        XCTAssertEqual(merged.map(\.close), [10, 99, 30])
    }

    private func bar(minute: Int64, close: Double) -> MinuteBar {
        MinuteBar(
            symbol: "TEST", minuteEpochSeconds: minute * 60,
            open: close, high: close, low: close, close: close,
            volume: 1
        )
    }
}
