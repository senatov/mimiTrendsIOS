import Foundation
import XCTest
@testable import MiMiTrends

final class RadarDailyChangesTests: XCTestCase {
    func testUsesPriorTradingSessionsAndExcludesTheEventDayAndOtherListings() throws {
        let calendar = RadarTradingMarket.unitedStates.calendar
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 10)))
        let reference = RadarDailyChangeReference(symbol: "AAPL", priceTime: date)
        // The current session starts on December 11 in New York. Its daily candle
        // is already present in the response even though it has yet to close.
        let dates = try (1...35).map {
            try XCTUnwrap(calendar.date(byAdding: .day, value: -$0, to: date))
        }.filter { (2...6).contains(calendar.component(.weekday, from: $0)) }
        let history = dates.enumerated().map { index, day in
            bar(for: day, symbol: "AAPL", close: Double(100 - index))
        }
        let opensToday = bar(for: date.addingTimeInterval(-1_800), symbol: "AAPL", close: 160)
        let otherListing = bar(for: dates[0], symbol: "AAPL.DE", close: 30)
        let duplicate = bar(for: dates[0].addingTimeInterval(-60), symbol: "AAPL", close: 30)
        let closes = reference.previousCloses(from: history.reversed() + [opensToday, otherListing, duplicate])
        XCTAssertEqual(closes, history.map(\.close))
        XCTAssertEqual(try XCTUnwrap(RadarDailyChangeReference.change(.day, price: 99, previousCloses: closes)),
                       -1, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(RadarDailyChangeReference.change(.week, price: 99, previousCloses: closes)),
                       (99.0 / 96 - 1) * 100, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(RadarDailyChangeReference.change(.month, price: 99, previousCloses: closes)),
                       (99.0 / 80 - 1) * 100, accuracy: 0.0001)
        XCTAssertNil(RadarDailyChangeReference.change(.month, price: 99, previousCloses: [100]))
    }

    func testCacheCoalescesRequestsAndReusesDailyBars() async {
        let calls = RequestCount()
        let date = Date(timeIntervalSince1970: 1_798_000_020)
        let bar = bar(for: date, symbol: "SIE.DE", close: 256)
        let cache = RadarDailyBarCache { _ in
            await calls.increment()
            try await Task.sleep(for: .milliseconds(50))
            return [bar]
        }
        let reference = RadarDailyChangeReference(symbol: "SIE.DE", priceTime: date)
        async let first = cache.bars(for: reference)
        async let second = cache.bars(for: reference)
        let both = await [first, second]
        let again = await cache.bars(for: reference)
        let count = await calls.count
        XCTAssertEqual(both, [[bar], [bar]])
        XCTAssertEqual(again, [bar])
        XCTAssertEqual(count, 1)
    }

    private func bar(for date: Date, symbol: String, close: Double) -> MinuteBar {
        MinuteBar(symbol: symbol, minuteEpochSeconds: Int64(date.timeIntervalSince1970) / 60 * 60,
                  open: close, high: close, low: close, close: close, volume: 1_000)
    }
}

private actor RequestCount {
    private(set) var count = 0

    func increment() { count += 1 }
}
