import Foundation
import XCTest
@testable import MiMiTrends

final class TradingPlanTests: XCTestCase {
    private let url = URL(string: "https://www.sec.gov/Archives/test.htm")!
    private let now = TradingPlan.date("2026-12-22")!

    private func block(_ person: String, _ details: String, until: String = "March 5, 2027") -> String {
        """
        <tr><td><ix:nonNumeric name="ecd:TrdArrIndName"><span>\(person)</span></ix:nonNumeric></td>
        <td><ix:nonNumeric name="ecd:TrdArrAdoptionDate">June 10, 2026</ix:nonNumeric></td>
        <td>\(details) <ix:nonFraction name="ecd:TrdArrSecuritiesAggAvailAmt">48,700</ix:nonFraction></td>
        <td><ix:nonNumeric name="ecd:TrdArrExpirationDate">\(until)</ix:nonNumeric></td></tr>
        """
    }

    private func parse(_ html: String, filed: String = "2026-07-29") -> [TradingPlan] {
        TradingPlanParser.parse(html, symbol: "TEST", filed: filed, form: "10-K", source: url)
    }

    func testPurchaseFirstAndExpiredPlansExcluded() {
        let html = block("Seller", "to sell") + block("Buyer", "to purchase up to")
            + block("Expired", "to buy", until: "December 21, 2026")
            + block("Unknown", "to purchase or sell")
        let plans = TradingPlan.current(parse(html), now: now)
        XCTAssertEqual(plans.map(\.person), ["Buyer", "Seller", "Unknown"])
        XCTAssertEqual(plans.map(\.direction), [.purchase, .sale, .review])
        XCTAssertEqual(plans.first?.amount, "48,700")
    }

    func testTerminationMatchesOnlySamePersonAndAdoption() {
        let plans = parse(block("A", "to purchase") + block("B", "to buy"))
        let cancellation = parse(block("A", "terminated"), filed: "2026-11-05")
        XCTAssertEqual(TradingPlan.current(plans + cancellation, now: now).map(\.person), ["B"])
    }

    func testUnrelatedParagraphDoesNotCancelPlan() {
        let html = """
        <div><ix:nonNumeric name="ecd:TrdArrIndName">A</ix:nonNumeric> to sell
        <ix:nonNumeric name="ecd:TrdArrExpirationDate">2027-03-05</ix:nonNumeric></div>
        <div>No other directors terminated a trading plan.</div>
        """
        XCTAssertEqual(parse(html).first?.direction, .sale)
    }

    func testAnnouncementDistinguishesExecutiveFromIssuer() {
        let header = "CEO Alex entered a 10b5-1 plan. "
        func announcements(_ text: String) -> [TradingPlan] {
            TradingPlanParser.announcements(header + text, symbol: "T", filed: "2026-12-01", source: url)
        }
        XCTAssertTrue(announcements("The company plans to purchase its shares.").isEmpty)
        let plans = announcements("Alex plans to purchase $560,000 worth of shares.")
        XCTAssertEqual(TradingPlan.current(plans, now: now).first?.direction, .purchase)
        XCTAssertTrue(TradingPlan.current(plans, now: now.addingTimeInterval(31 * 86400)).isEmpty)
        XCTAssertNil(TradingPlanParser.exhibit(in: "<a href='https://example.com/a.htm'>99.1</a>", relativeTo: url))
        XCTAssertEqual(TradingPlanParser.exhibit(in: "<a href='release.htm'>99.1</a>", relativeTo: url)?.lastPathComponent,
                       "release.htm")
    }

    func testBothExecutivesRemainVisibleUntilAnnouncedWindow() throws {
        let text = """
        CEO Jia and president Wang entered 10b5-1 plans. Jia plans to purchase $560,000 of stock.
        Wang plans to purchase $50,000 of shares. The first trade window opens on or around August 25, 2025.
        """
        let plans = TradingPlanParser.announcements(text, symbol: "FFAI", filed: "2025-05-27", source: url)
        XCTAssertEqual(plans.map(\.person), ["Jia", "Wang"])
        XCTAssertEqual(plans.first?.earliest, "August 25, 2025")
        XCTAssertEqual(TradingPlan.current(plans, now: try XCTUnwrap(TradingPlan.date("2025-08-01"))).count, 2)
        XCTAssertEqual(TradingPlan.classify("option to purchase common shares"), .review)
    }

    func testDocumentPipelineAndMissingTicker() async throws {
        let filing = "<html>" + block("Buyer", "to buy") + "</html>"
        let service = TradingPlanService { request in
            let url = try XCTUnwrap(request.url)
            let data: String
            switch url.lastPathComponent {
            case "company_tickers.json": data = #"{"0":{"ticker":"TEST","cik_str":12}}"#
            case "CIK0000000012.json":
                data = #"{"filings":{"recent":{"form":["10-Q"],"items":[""],"filingDate":["2026-11-01"],"accessionNumber":["0000000012-26-000001"],"primaryDocument":["q.htm"]}}}"#
            default: data = filing
            }
            return (Data(data.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let report = try await service.scan(["TEST", "MISSING"], now: now)
        XCTAssertEqual(report.plans.first?.person, "Buyer")
        XCTAssertEqual(report.checked, 1)
        XCTAssertEqual(report.missing, ["MISSING"])
    }
}
