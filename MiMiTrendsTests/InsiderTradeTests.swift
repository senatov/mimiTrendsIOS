import Foundation
import XCTest
@testable import MiMiTrends

final class InsiderTradeTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func sample(_ side: InsiderSide, age: Double = 60, index: Int = 1) throws -> InsiderTrade {
        let timestamp = now.addingTimeInterval(-age).ISO8601Format()
        let suffix = side == .buy ? "P" : "S"
        let html = """
        {ticker:"TEST",company_name:"Sample",insider_name:"Example",insider_role:null,
        shares:20,price_per_share:1.5,value:30,is_10b5_1:!0,transaction_date:"2026-01-01",
        filed_at:"\(timestamp)",transaction_type:"\(side.rawValue)",
        row_key:"0000000001-26-\(String(format: "%06d", index))|\(suffix)",key:"a"}
        """
        return try XCTUnwrap(InsiderTrade.parse(html.replacing("\n", with: ""), side: side, now: now).first)
    }

    func testSnapshotReconciliation() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try InsiderStore(url: url)
        var buy = try sample(.buy)
        let sale = try sample(.sell)
        XCTAssertTrue(buy.plan)
        XCTAssertTrue(sale.disclosureRow.isDisclosure)
        try store.ingest([buy, sample(.buy, age: 86401)], side: .buy, now: now)
        try store.ingest([sale], side: .sell, now: now)
        buy.firstSeen = now.addingTimeInterval(1800)
        try store.ingest([buy], side: .buy, now: buy.firstSeen)
        let rows = try store.visible(now: buy.firstSeen)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.first?.firstSeen, now)
        try store.hide([buy.id])
        let reopened = try InsiderStore(url: url)
        try reopened.ingest([buy], side: .buy, now: buy.firstSeen)
        XCTAssertEqual(try reopened.visible(now: buy.firstSeen), [sale])
        XCTAssertTrue(try reopened.visible(now: now.addingTimeInterval(86400)).isEmpty)
    }

    func testInclusiveBoundaryAndLateDelivery() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try InsiderStore(url: url)
        let boundary = try sample(.buy, age: 86400)
        try store.ingest([boundary], side: .buy, now: now)
        XCTAssertEqual(try store.visible(now: now), [boundary])
        let later = now.addingTimeInterval(1800)
        XCTAssertTrue(try store.visible(now: later).isEmpty)
        let delayed = try sample(.buy, age: 120)
        try store.ingest([delayed], side: .buy, now: later)
        XCTAssertEqual(try store.visible(now: later), [delayed])
        XCTAssertNil(RadarSignalPrice.display(delayed.disclosureRow, rates: nil, currency: "USD").convertedAmount)
    }

    func testMultiplePagesWithTiesAtCutoff() async throws {
        let trades = try (1...42).map { try sample(.sell, age: Double($0 / 2), index: $0) }
        let cutoff = trades[39].filed
        var calls = 0
        let rows = try await InsiderFeed.collect(first: Array(trades.prefix(20)), since: cutoff) { cursor, limit in
            calls += 1
            return Array(trades.filter { $0.filed < cursor }.prefix(limit))
        }
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(rows.filter { $0.filed >= cutoff }.count, 41)
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
    }

    func testFullPageAtOneTimestamp() async throws {
        let trades = try (1...23).map { try sample(.buy, index: $0) }
        let rows = try await InsiderFeed.collect(first: Array(trades.prefix(20)), since: trades[0].filed) { _, limit in
            XCTAssertEqual(limit, 40)
            return trades
        }
        XCTAssertEqual(rows.count, 23)
    }

    func testRepeatedPageDoesNotAdvanceCheckpoint() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try InsiderStore(url: url)
        let page = try (1...20).map { try sample(.buy, age: Double($0), index: $0) }
        try store.ingest(page, side: .buy, now: now)
        let later = now.addingTimeInterval(1800)
        XCTAssertEqual(store.cutoff(side: .sell, now: later), later.addingTimeInterval(-86400))
        do {
            let rows = try await InsiderFeed.collect(first: page, since: now.addingTimeInterval(-60)) { _, _ in page }
            try store.ingest(rows, side: .buy, now: later)
            XCTFail("Repeated page must fail")
        } catch let error as URLError { XCTAssertEqual(error.code, .cannotParseResponse) }
        XCTAssertEqual(store.cutoff(side: .buy, now: later), now)
    }

    func testRejectsBrokenResponses() {
        XCTAssertThrowsError(try InsiderTrade.parse("Unavailable", side: .sell, now: now))
        XCTAssertThrowsError(try InsiderTrade.parse("{ticker:\"T\",filed_at:null}", side: .buy, now: now))
    }
}
