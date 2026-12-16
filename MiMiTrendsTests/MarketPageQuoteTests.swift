import Foundation
import XCTest
@testable import MiMiTrends

final class MarketPageQuoteTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_793_617_200) // 2026-11-02 12:00 Berlin

    func testLiveDailyRiseWithoutCandlesOrLocalHistory() throws {
        let fresh = row(wkn: "863186", item: "41789", bid: "399,8000&nbsp;€",
                        ask: "400,0000&nbsp;€", time: "11:59:30")
        let html = String(repeating: fresh, count: 10)
        let quote = try XCTUnwrap(LangSchwarzQuoteSource.decode(html, now: now).first)
        let time = quote.observedAtMillis
        let settings = RadarScanPreferences()
        let signal = try XCTUnwrap(LSQuoteMoveDetector.dailyRise(quote, nowMillis: time, settings: settings))
        XCTAssertEqual(signal.windowChangePercent, 3.39)
        XCTAssertEqual(signal.signalWindowLabel, "1D")
        XCTAssertEqual(signal.dataStatus, "QUOTE_NO_VOLUME")
        XCTAssertEqual(RadarSignalSelection.includingLiveQuotes([signal], history: [], limit: 5).first?.symbol, "LS:41789")
        XCTAssertNil(LSQuoteMoveDetector.dailyRise(quote, nowMillis: time + 91_000, settings: settings))
        for value in ["-3,39", "+0,32", "N/A"] {
            let page = html.replacingOccurrences(of: "+3,39", with: value)
            let other = try XCTUnwrap(LangSchwarzQuoteSource.decode(page, now: now).first)
            XCTAssertNil(LSQuoteMoveDetector.dailyRise(other, nowMillis: time, settings: settings))
        }
    }

    func testLangSchwarzConvertsUSDAndRejectsStaleRows() throws {
        let fresh = row(wkn: "A0WMPJ", item: "41849", bid: "33,5500&nbsp;€",
                        ask: "33,6000&nbsp;€", time: "11:59:30")
        let dollars = row(wkn: "A0WMPK", item: "41850", bid: "33,5500&nbsp;$",
                          ask: "33,6000&nbsp;$", time: "11:59:30")
        let stale = row(wkn: "A0WMPL", item: "41851", bid: "33,5500&nbsp;€",
                        ask: "33,6000&nbsp;€", time: "11:20:00")
        let html = "<table>" + Array(repeating: fresh, count: 10).joined() + dollars + stale + "</table>"
        let quotes = try LangSchwarzQuoteSource.decode(html, now: now,
                                                        euroUSD: (1.12, Int64(now.timeIntervalSince1970 * 1_000)))
        XCTAssertEqual(quotes.count, 2)
        XCTAssertEqual(quotes.first(where: { $0.identifier == "41849" })?.midpointEUR, 33.575)
        XCTAssertEqual(quotes.first(where: { $0.identifier == "41850" })?.midpointEUR ?? 0,
                       33.575 / 1.12, accuracy: 0.0001)
    }

    func testLangSchwarzStaleQuotesAreClassifiedAsNoFreshQuotes() {
        let stale = row(wkn: "A0WMPL", item: "41851", bid: "33,5500&nbsp;€",
                        ask: "33,6000&nbsp;€", time: "11:20:00")
        let html = "<table>" + Array(repeating: stale, count: 10).joined() + "</table>"
        XCTAssertThrowsError(try LangSchwarzQuoteSource.decode(html, now: now)) { error in
            XCTAssertEqual(error as? LangSchwarzQuoteError, .noFreshQuotes)
        }
    }

    func testWallstreetOnlineConvertsUSDWithFreshFXAndRejectsStaleFX() throws {
        let page = wsoPage(price: "112,00", currency: "USD", time: "11:59:30")
        let rate = try WallstreetOnlineQuoteSource.decodeEURUSD(
            Data(wsoPage(price: "1,1200", currency: "USD", time: "11:59:30").utf8), now: now
        )
        let quote = try WallstreetOnlineQuoteSource.decode(Data(page.utf8), instrumentID: "/aktien/example-aktie",
                                                             euroUSD: rate, now: now)
        XCTAssertEqual(quote.priceEUR, 100, accuracy: 0.0001)
        XCTAssertEqual(quote.sourceCurrency, "USD")
        XCTAssertThrowsError(try WallstreetOnlineQuoteSource.decode(
            Data(page.utf8), instrumentID: "/aktien/example-aktie",
            euroUSD: (rate.rate, rate.observedAt - 6 * 60_000), now: now
        ))
    }

    private func row(wkn: String, item: String, bid: String, ask: String, time: String) -> String {
        """
        <tr><td><div>\(wkn)</div></td><td><a href="/de/aktie/example-aktie">Example AG</a></td>
        <td><span item="\(item)@1" field="bidWithCurrencySymbol">\(bid)</span></td>
        <td><span item="\(item)@1" field="askWithCurrencySymbol">\(ask)</span></td>
        <td></td><td><span field="midPerf1dRelWithPercentSign"><span>+3,39&nbsp;%</span></span></td><td><span field="midTime">\(time)</span></td></tr>
        """
    }

    private func wsoPage(price: String, currency: String, time: String) -> String {
        """
        <div class="marketchange" currency="$"><div class="float-start quoteValue"><span>\(price)</span></div>
        <div table="quotes" class="quote_currency">\(currency)</div>
        <span data-push=";ls;quotes;123@1@1;tt">\(time)</span>
        <div class="float-start askbidBox"></div>
        """
    }
}
