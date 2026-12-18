import Foundation
import XCTest
@testable import MiMiTrends

final class EDGARInsiderTests: XCTestCase {
    func testParsesPurchasesOnlyAndKeepsContext() throws {
        let earliestSeen = Date(timeIntervalSince1970: 1_798_000_100)
        let acceptedAt = earliestSeen.addingTimeInterval(-60)
        let url = try XCTUnwrap(URL(string: "https://www.sec.gov/example"))
        let data = Data(Self.xml.utf8)
        let filing = try XCTUnwrap(EDGARInsiderFiling.parse(data, id: "test", acceptedAt: acceptedAt,
                                                           firstSeenAt: earliestSeen, documentURL: url))
        XCTAssertEqual(filing.symbol, "BRK-B")
        XCTAssertEqual(filing.owners, ["Test Owner, CFO / Director"])
        XCTAssertTrue(filing.isTradingPlan)
        XCTAssertTrue(filing.isAmendment)
        XCTAssertEqual(filing.acceptedAt, acceptedAt)
        XCTAssertEqual(filing.firstSeenAt, earliestSeen)
        XCTAssertEqual(filing.documentURL, url)
        XCTAssertEqual(filing.purchases.count, 1)
        XCTAssertEqual(filing.purchases.first?.tradeDate, "2026-12-15")
        XCTAssertEqual(filing.purchases.first?.value, 1_250)
        XCTAssertEqual(filing.purchases.first?.notes, ["Private transaction."])
    }

    func testRawXMLURLStripsTheEDGARStylesheetDirectory() throws {
        let urls = try XCTUnwrap(EDGARInsiderService.filingURLs(
            cik: 1067983, accession: "0001067983-26-123456", primaryDocument: "xslF345X06/form4.xml"
        ))
        XCTAssertEqual(urls.xml.absoluteString, "https://www.sec.gov/Archives/edgar/data/1067983/000106798326123456/form4.xml")
        XCTAssertTrue(urls.index.absoluteString.hasSuffix("/0001067983-26-123456-index.htm"))
        XCTAssertNil(EDGARInsiderService.filingURLs(cik: 1, accession: "../bad", primaryDocument: "form4.xml"))
    }

    func testServiceUsesPublicationWindowAndAvoidsRepeatedRequests() async throws {
        let stub = EDGARStub()
        let service = EDGARInsiderService(persistFirstSeen: false) { try await stub.load($0) }
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-18T19:00:00Z"))
        let filings = try await service.purchases(for: "BRK-B", now: now)
        let cached = try await service.purchases(for: "BRK-B", now: now.addingTimeInterval(30))
        XCTAssertEqual(filings, cached)
        XCTAssertEqual(filings.map(\.id), ["0001067983-26-123456"])
        XCTAssertEqual(filings.first?.firstSeenAt, now)
        let paths = await stub.paths
        XCTAssertEqual(paths.count, 4)
        XCTAssertTrue(paths.last?.hasSuffix("/form4.xml") == true)
    }

    fileprivate static let xml = """
    <?xml version="1.0"?>
    <ownershipDocument>
      <documentType>4/A</documentType>
      <aff10b5One>1</aff10b5One>
      <issuer><issuerTradingSymbol>BRK.B</issuerTradingSymbol></issuer>
      <reportingOwner>
        <reportingOwnerId><rptOwnerName>Test Owner</rptOwnerName></reportingOwnerId>
        <reportingOwnerRelationship>
          <isDirector>true</isDirector><isOfficer>1</isOfficer><officerTitle>CFO</officerTitle>
        </reportingOwnerRelationship>
      </reportingOwner>
      <nonDerivativeTable>
        \(row("nonDerivativeTransaction", code: "P", direction: "A", price: "50"))
        \(row("nonDerivativeTransaction", code: "A", direction: "A", price: "50"))
        \(row("nonDerivativeTransaction", code: "S", direction: "D", price: "50"))
        \(row("nonDerivativeTransaction", code: "P", direction: "A", price: "0"))
        \(row("nonDerivativeTransaction", code: "P", direction: "A", price: "50invalid"))
      </nonDerivativeTable>
      <derivativeTable>\(row("derivativeTransaction", code: "P", direction: "A", price: "50"))</derivativeTable>
      <footnotes><footnote id="F1">Private transaction.</footnote></footnotes>
    </ownershipDocument>
    """

    private static func row(_ type: String, code: String, direction: String, price: String) -> String {
        """
        <\(type)>
          <securityTitle><value>Common Stock</value></securityTitle>
          <transactionDate><value>2026-12-15</value></transactionDate>
          <transactionCoding><transactionCode>\(code)</transactionCode></transactionCoding>
          <transactionAmounts>
            <transactionShares><value>25</value></transactionShares>
            <transactionPricePerShare><value>\(price)</value><footnoteId id="F1"/></transactionPricePerShare>
            <transactionAcquiredDisposedCode><value>\(direction)</value></transactionAcquiredDisposedCode>
          </transactionAmounts>
        </\(type)>
        """
    }
}

private actor EDGARStub {
    private(set) var paths: [String] = []

    func load(_ request: URLRequest) throws -> (Data, URLResponse) {
        let url = try XCTUnwrap(request.url)
        paths.append(url.path)
        let text: String
        switch url.lastPathComponent {
        case "company_tickers.json":
            text = #"{"0":{"cik_str":1067983,"ticker":"BRK-B"}}"#
        case "CIK0001067983.json":
            text = """
            {"filings":{"recent":{
             "form":["4","4","4","4","3"],
             "accessionNumber":["0001067983-26-123455","0001067983-26-123456","0001067983-26-123457","0001067983-26-123458","0001067983-26-123459"],
             "acceptanceDateTime":["2026-12-18T16:00:00Z","2026-12-18T15:00:00.000Z","2026-12-01T10:00:00Z","2026-12-18T20:00:00Z","2026-12-18T15:00:00Z"],
             "primaryDocument":["invalid.xml","xslF345X06/form4.xml","stale.xml","future.xml","wrong.xml"]
            }}}
            """
        case "invalid.xml":
            text = "<html/>"
        case "form4.xml":
            text = EDGARInsiderTests.xml
        default:
            throw URLError(.unsupportedURL)
        }
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        return (Data(text.utf8), response)
    }
}

extension RadarSignalSelectionTests {
    func testInsiderSnapshotExpiresAndDismissalSurvivesRefresh() throws {
        let start = Date(timeIntervalSince1970: 1_798_000_100)
        let row = event("BRK-B", source: "Rapid rise", at: 100)
        func filing(_ id: String, after seconds: Double) -> EDGARInsiderFiling {
            let time = start.addingTimeInterval(seconds)
            return EDGARInsiderFiling(id: id, symbol: row.symbol, owners: [], acceptedAt: time,
                firstSeenAt: time, documentURL: URL(string: "https://www.sec.gov/")!,
                isAmendment: false, isTradingPlan: false, purchases: [])
        }
        let first = filing("original", after: 0)
        var rows = RadarInsiderRows()
        rows.observe(row, purchases: [first], now: start)
        let later = start.addingTimeInterval(7199)
        rows.observe(row, purchases: [first], now: later)
        XCTAssertEqual(rows.merge([], identities: [:], now: later).first?.isSavedWatch, true)
        XCTAssertEqual(rows.merge([row], identities: [:], now: later), [row])
        XCTAssertTrue(rows.merge([], identities: [:], now: start.addingTimeInterval(7200)).isEmpty)
        rows.hide(row, purchases: [first], now: later)
        rows = try JSONDecoder().decode(RadarInsiderRows.self, from: JSONEncoder().encode(rows))
        rows.observe(row, purchases: [first], now: later)
        XCTAssertTrue(rows.merge([row], identities: [:], now: later).isEmpty)
        rows.observe(row, purchases: [filing("new", after: 7199), first], now: later)
        XCTAssertEqual(rows.merge([], identities: [:], now: later).first?.symbol, row.symbol)
    }
}

final class OpenInsiderTests: XCTestCase {
    private func row(time: String, kind: String = "P - Purchase", value: String = "+$35,000") -> String {
        """
        <tr><td>M</td><td><div><a href="http://www.sec.gov/Archives/edgar/data/123/000123456726000111/xslF345X03/file.xml">2026-07-14 \(time)</a></div></td>
        <td>2026-07-10</td><td><b><a href="/BRK.B">BRK.B</a></b></td><td><a href="/BRK.B">A &amp; B</a></td>
        <td><a title="owner">Smith</a></td><td>CFO</td><td>\(kind)</td><td>$35.00</td><td>+1,000</td>
        <td>5,000</td><td>+25%</td><td>\(value)</td><td></td></tr>
        """
    }

    func testRollingWindowUsesEasternFilingTimeAndLatestPurchase() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-07-14T20:00:00Z"))
        let html = row(time: "15:30:00") + row(time: "13:15:00") + row(time: "15:59:00", kind: "S - Sale")
        let filings = OpenInsider.parse(html, now: now)
        XCTAssertEqual(filings.count, 1)
        let latest = try XCTUnwrap(filings.first)
        XCTAssertEqual(latest.acceptedAt, now.addingTimeInterval(-1800))
        XCTAssertEqual(latest.symbol, "BRK-B")
        XCTAssertEqual(latest.id, "0001234567-26-000111")
        XCTAssertEqual(latest.documentURL.scheme, "https")
        XCTAssertEqual(latest.openInsiderCompany, "A & B")
        XCTAssertEqual(latest.purchases.first?.value, 35000)
        XCTAssertTrue(OpenInsider.parse(row(time: "09:59:59") + row(time: "16:00:01")
            + row(time: "15:00:00", value: "+$24,999"), now: now).isEmpty)
    }

    func testLatestFilingWinsAcrossListingsEvenWhenOlderTickerIsRanked() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-07-14T20:00:00Z"))
        let oldHTML = row(time: "10:30:00").replacingOccurrences(of: "BRK.B", with: "ALT")
            .replacingOccurrences(of: "000111", with: "000110")
        let filings = OpenInsider.parse(oldHTML + row(time: "15:00:00"), now: now)
        XCTAssertEqual(filings.count, 2)
        var rows = RadarInsiderRows()
        for filing in filings { rows.observe(filing.disclosureRow, purchases: [filing], now: now) }
        let identities = ["ALT": "US0846707026", "BRK-B": "US0846707026"]
        let ranked = try XCTUnwrap(filings.last).disclosureRow
        XCTAssertEqual(rows.merge([ranked], identities: identities, now: now).map(\.symbol), ["BRK-B"])
    }

    func testCrossSourceOrderAndDismissal() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-07-14T20:00:00Z"))
        let summary = try XCTUnwrap(OpenInsider.parse(row(time: "15:30:00"), now: now).first)
        var primary = summary
        primary.openInsiderCompany = nil
        let older = try XCTUnwrap(OpenInsider.parse(row(time: "11:00:00"), now: now).first)
        XCTAssertEqual(EDGARInsiderFiling.newest([primary, summary]), primary)
        XCTAssertEqual(EDGARInsiderFiling.newest([summary, older]), summary)
        var rows = RadarInsiderRows()
        for filing in [summary, primary, older, summary] {
            rows.observe(filing.disclosureRow, purchases: [filing], now: now)
        }
        XCTAssertEqual(rows.filings(now: now)["BRK-B"], [primary])
        XCTAssertEqual(rows.merge([summary.disclosureRow], identities: [:], now: now).count, 1)
        rows.hide(primary.disclosureRow, purchases: [primary], now: now)
        rows.observe(summary.disclosureRow, purchases: [summary], now: now)
        XCTAssertTrue(rows.merge([], identities: [:], now: now).isEmpty)
    }
}
