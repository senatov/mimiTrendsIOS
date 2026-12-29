import Foundation
import XCTest
@testable import MiMiTrends

final class LSMinuteBarBuilderTests: XCTestCase {

    func testAggregatesSamplesIntoMinuteBar() async throws {
        let builder = LSMinuteBarBuilder()
        let base: Int64 = 1_800_000_000 / 60 * 60

        // Three samples within the same minute
        let samples = [
            LSMinuteBarBuilder.Sample(yahooSymbol: "SAP.DE", midpointEUR: 100.0, observedAtMillis: (base + 10) * 1_000),
            LSMinuteBarBuilder.Sample(yahooSymbol: "SAP.DE", midpointEUR: 105.0, observedAtMillis: (base + 30) * 1_000),
            LSMinuteBarBuilder.Sample(yahooSymbol: "SAP.DE", midpointEUR: 98.0, observedAtMillis: (base + 50) * 1_000),
        ]

        // Ingest within the same minute — no completed bars yet
        let completed = await builder.ingest(samples, nowMillis: (base + 55) * 1_000)
        XCTAssertTrue(completed.isEmpty)

        // Current bar should reflect OHLC from samples
        let currentOpt = await builder.currentBar(symbol: "SAP.DE")
        let current = try XCTUnwrap(currentOpt)
        XCTAssertEqual(current.open, 100.0)
        XCTAssertEqual(current.high, 105.0)
        XCTAssertEqual(current.low, 98.0)
        XCTAssertEqual(current.close, 98.0)
        XCTAssertEqual(current.currency, "EUR")
        XCTAssertEqual(current.volumeStatus, .missing)
    }

    func testCompletesBarWhenMinuteRollsOver() async throws {
        let builder = LSMinuteBarBuilder()
        let base: Int64 = 1_800_000_000 / 60 * 60

        // Sample in minute N
        _ = await builder.ingest([
            LSMinuteBarBuilder.Sample(yahooSymbol: "SAP.DE", midpointEUR: 100.0, observedAtMillis: (base + 30) * 1_000),
        ], nowMillis: (base + 30) * 1_000)

        // Sample in minute N+1 — should complete minute N
        let completed = await builder.ingest([
            LSMinuteBarBuilder.Sample(yahooSymbol: "SAP.DE", midpointEUR: 102.0, observedAtMillis: (base + 60 + 10) * 1_000),
        ], nowMillis: (base + 60 + 10) * 1_000)

        XCTAssertEqual(completed.count, 1)
        let bar = try XCTUnwrap(completed.first)
        XCTAssertEqual(bar.minuteEpochSeconds, base)
        XCTAssertEqual(bar.open, 100.0)
        XCTAssertEqual(bar.close, 100.0)
        XCTAssertEqual(bar.currency, "EUR")
    }

    func testFlushesStaleAccumulatorOnIngest() async throws {
        let builder = LSMinuteBarBuilder()
        let base: Int64 = 1_800_000_000 / 60 * 60

        // Sample in minute N
        _ = await builder.ingest([
            LSMinuteBarBuilder.Sample(yahooSymbol: "SAP.DE", midpointEUR: 100.0, observedAtMillis: (base + 30) * 1_000),
        ], nowMillis: (base + 30) * 1_000)

        // No new sample, but time has moved to minute N+2 — stale accumulator flushed
        let completed = await builder.ingest([], nowMillis: (base + 120) * 1_000)
        XCTAssertEqual(completed.count, 1)
        let bar = try XCTUnwrap(completed.first)
        XCTAssertEqual(bar.minuteEpochSeconds, base)
    }

    func testPathMappingRegistration() async {
        let builder = LSMinuteBarBuilder()
        await builder.registerMapping(path: "/de/aktie/sap-se", yahooSymbol: "SAP.DE")
        let resolved = await builder.yahooSymbol(forPath: "/de/aktie/sap-se")
        XCTAssertEqual(resolved, "SAP.DE")
        let unknown = await builder.yahooSymbol(forPath: "/de/aktie/unknown")
        XCTAssertNil(unknown)
    }

    func testResetClearsState() async {
        let builder = LSMinuteBarBuilder()
        let base: Int64 = 1_800_000_000 / 60 * 60

        _ = await builder.ingest([
            LSMinuteBarBuilder.Sample(yahooSymbol: "SAP.DE", midpointEUR: 100.0, observedAtMillis: (base + 30) * 1_000),
        ], nowMillis: (base + 30) * 1_000)

        await builder.reset()
        let current = await builder.currentBar(symbol: "SAP.DE")
        XCTAssertNil(current)
    }
}

final class MinuteBarCurrencyTests: XCTestCase {

    func testDefaultCurrencyForGermanSymbol() {
        XCTAssertEqual(MinuteBar.defaultCurrency(for: "SAP.DE"), "EUR")
        XCTAssertEqual(MinuteBar.defaultCurrency(for: "sap.de"), "EUR")
    }

    func testDefaultCurrencyForUSSymbol() {
        XCTAssertEqual(MinuteBar.defaultCurrency(for: "AAPL"), "USD")
        XCTAssertEqual(MinuteBar.defaultCurrency(for: "MSFT"), "USD")
    }

    func testInitWithExplicitCurrency() {
        let bar = MinuteBar(symbol: "AAPL", minuteEpochSeconds: 1_800_000_000,
                            open: 100, high: 110, low: 90, close: 105,
                            volume: 1000, currency: "EUR")
        XCTAssertEqual(bar.currency, "EUR")
    }

    func testInitWithoutCurrencyUsesDefault() {
        let germanBar = MinuteBar(symbol: "SAP.DE", minuteEpochSeconds: 1_800_000_000,
                                  open: 100, high: 110, low: 90, close: 105, volume: 1000)
        XCTAssertEqual(germanBar.currency, "EUR")

        let usBar = MinuteBar(symbol: "AAPL", minuteEpochSeconds: 1_800_000_000,
                              open: 100, high: 110, low: 90, close: 105, volume: 1000)
        XCTAssertEqual(usBar.currency, "USD")
    }

    func testCodableRoundTripPreservesCurrency() throws {
        let bar = MinuteBar(symbol: "SAP.DE", minuteEpochSeconds: 1_800_000_000,
                            open: 100, high: 110, low: 90, close: 105,
                            volume: 1000, currency: "EUR")
        let data = try JSONEncoder().encode(bar)
        let decoded = try JSONDecoder().decode(MinuteBar.self, from: data)
        XCTAssertEqual(decoded.currency, "EUR")
        XCTAssertEqual(decoded, bar)
    }

    func testDecodingLegacyBarWithoutCurrency() throws {
        // Simulates a bar stored before the currency field was added
        let legacyJSON = """
        {
            "symbol": "SAP.DE",
            "minuteEpochSeconds": 1800000000,
            "open": 100,
            "high": 110,
            "low": 90,
            "close": 105,
            "volume": 1000,
            "volumeStatus": "REPORTED"
        }
        """
        let decoded = try JSONDecoder().decode(MinuteBar.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.currency, "EUR") // Derived from .DE suffix
    }
}
