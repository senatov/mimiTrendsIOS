import XCTest
@testable import MiMiTrends

final class MarketRadarScannerTests: XCTestCase {
    func testCachedEmptyOpeningChartExpiresAfterFiveMinutes() {
        let cached = YahooSymbolResolution(symbol: "AMD.DE", summary: "",
            providerEvidence: ["Yahoo: Yahoo identifies AMD.DE; XETRA; usable minute bars 0."],
            checkedAtMillis: 1_000, retryAfterMillis: 86_401_000)
        XCTAssertEqual(cached.effectiveRetryMillis, 301_000)
    }

    func testInterleavesDistinctSymbolsFromBothDiscoverySources() {
        XCTAssertEqual(
            MarketRadarScanner.interleave(["AAPL", "MSFT", "NVDA"], ["NVDA", "TSLA", "AMD"], limit: 5),
            ["AAPL", "NVDA", "MSFT", "TSLA", "AMD"]
        )
    }

    func testPreMarketAndXetraCandidatesReachTheSamePriorityBatch() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-03T13:00:00Z"))
        let sessions = RadarTradingSessions(at: now)
        XCTAssertEqual(sessions.us, .preMarket)
        XCTAssertEqual(sessions.german, .regular)

        let us = (0..<30).map { index in
            TradingViewVolatilityCandidate(
                company: RadarCompanyCandidate(symbol: "US\(index)", name: "US", isin: "US\(index)"),
                score: Double(1_000_000 - index)
            )
        }
        let german = (0..<6).map { index in
            TradingViewVolatilityCandidate(
                company: RadarCompanyCandidate(symbol: "DE\(index).DE", name: "DE", isin: "DE\(index)"),
                score: Double(10 - index)
            )
        }
        let ordered = MarketRadarScanner.orderedDropCandidates(us, german, usPhase: sessions.us)
        let verifiedISINs = Set(ordered.compactMap(\.isin)).subtracting(["US0", "DE0"])
        let eligible = MarketRadarScanner.eixCandidates(ordered, availableISINs: verifiedISINs)
        let urgent = Array(eligible.map(\.symbol).prefix(RadarScanPool.maximumShortDrops))
        let pool = RadarScanPool.withRetainedSymbols([], ranked: [], watchlist: [], drops: urgent)
        let batch = MarketRadarScanner.candleBatch(pool, processed: [], prioritySymbol: nil,
            urgentSymbols: urgent, lastScannedAt: [:], now: now)

        XCTAssertEqual(Array(batch.prefix(8)),
                       ["US1", "DE1.DE", "US2", "DE2.DE", "US3", "DE3.DE", "US4", "DE4.DE"])
    }

    func testDropSnapshotBridgesFailuresWithinTheSameSession() {
        let start = Date(timeIntervalSince1970: 10_000)
        let loaded = start.addingTimeInterval(300)
        let candidate = TradingViewVolatilityCandidate(
            company: RadarCompanyCandidate(symbol: "AAPL", name: "Apple"), score: 100
        )
        var snapshot = RadarDropSnapshot()

        XCTAssertEqual(snapshot.update([candidate], sessionStart: start, now: loaded).count, 1)
        XCTAssertEqual(snapshot.update(nil, sessionStart: start, now: loaded + 60).count, 1)
        XCTAssertEqual(snapshot.update(nil, sessionStart: start, now: loaded + 179).count, 1)
        XCTAssertTrue(snapshot.update(nil, sessionStart: start, now: loaded + 180).isEmpty)

        _ = snapshot.update([candidate], sessionStart: start, now: loaded)
        XCTAssertTrue(snapshot.update(nil, sessionStart: start + 360, now: loaded + 60).isEmpty)

        _ = snapshot.update([candidate], sessionStart: start, now: loaded)
        XCTAssertTrue(snapshot.update([], sessionStart: start, now: loaded + 60).isEmpty)
        XCTAssertTrue(snapshot.update(nil, sessionStart: start, now: loaded + 120).isEmpty)
    }

    func testActiveCandidatesTakePriorityWithin255Slots() {
        let activeUS = ["INTC", "KO"] + (0..<94).map { "A\($0)" }
        let activeGerman = (0..<70).map { "G\($0).DE" }
        let volatility = (0..<300).map { "V\($0)" }
        let pool = RadarScanPool.prioritizedSymbols(
            activeUS: activeUS, activeGerman: activeGerman,
            volatileUS: ["INTC"] + volatility, volatileGerman: ["G0.DE"],
            germanOpen: true, usOpen: true)
        XCTAssertEqual(pool.count, 255)
        XCTAssertEqual(Set(pool).count, 255)
        XCTAssertEqual(Array(pool.prefix(4)), ["INTC", "G0.DE", "KO", "G1.DE"])
        XCTAssertEqual(pool[160], "V0")
        XCTAssertFalse(pool.contains("G64.DE"))

        let usOnly = RadarScanPool.prioritizedSymbols(
            activeUS: activeUS, activeGerman: activeGerman,
            volatileUS: volatility, volatileGerman: ["G0.DE"],
            germanOpen: false, usOpen: true)
        XCTAssertEqual(usOnly.count, 255)
        XCTAssertFalse(usOnly.contains { $0.hasSuffix(".DE") })
    }

    func testStrongRisersGetReservedScanSlotsAfterFirstTradingHour() {
        let pool = RadarScanPool.prioritizedSymbols(
            activeUS: (0..<96).map { "A\($0)" }, activeGerman: [],
            strongUS: ["CUE"], strongGerman: ["CA1.DE"],
            volatileUS: [], volatileGerman: [], germanOpen: true, usOpen: true)
        XCTAssertEqual(Array(pool.prefix(2)), ["CUE", "CA1.DE"])
        let before = ISO8601DateFormatter().date(from: "2026-11-18T15:29:00Z")!
        let after = ISO8601DateFormatter().date(from: "2026-11-18T15:30:00Z")!
        XCTAssertFalse(MarketRadarScanner.canScanStrongRisers(market: .unitedStates, at: before))
        XCTAssertTrue(MarketRadarScanner.canScanStrongRisers(market: .unitedStates, at: after))
        let germanBefore = ISO8601DateFormatter().date(from: "2026-11-18T08:59:00Z")!
        let germanAfter = ISO8601DateFormatter().date(from: "2026-11-18T09:00:00Z")!
        XCTAssertFalse(MarketRadarScanner.canScanStrongRisers(market: .germany, at: germanBefore))
        XCTAssertTrue(MarketRadarScanner.canScanStrongRisers(market: .germany, at: germanAfter))
    }

    func testYahooScanRotatesAcrossBoundedBatches() {
        let symbols = ["A", "B", "C", "D", "E", "F"]
        XCTAssertEqual(MarketRadarScanner.scanSlice(symbols, offset: 0, limit: 4), ["A", "B", "C", "D"])
        XCTAssertEqual(MarketRadarScanner.scanSlice(symbols, offset: 4, limit: 4), ["E", "F", "A", "B"])
        XCTAssertEqual(MarketRadarScanner.scanSlice([], offset: 0, limit: 4), [])
    }

    func testInitialScanDoesNotRecheckSymbolsWhenRejectedCandidatesLeavePool() {
        let remaining = ["A", "D", "E", "F", "G", "H"]
        let batch = MarketRadarScanner.scanBatch(
            remaining, processed: ["A", "B", "C", "D"], offset: 4, limit: 4
        )
        XCTAssertEqual(batch, ["E", "F", "G", "H"])
    }

    func testSelectedAndTopCandidatesAreRecheckedWithoutStarvingPendingSymbols() {
        let symbols = (0..<30).map { "S\($0)" } + ["AAPL"]
        let now = Date(timeIntervalSince1970: 10_000)
        let processed = Set(symbols.prefix(16))
        let batch = MarketRadarScanner.candleBatch(symbols, processed: processed,
            prioritySymbol: " aapl ", lastScannedAt: ["AAPL": now.addingTimeInterval(-61),
                "S0": now.addingTimeInterval(-61), "S1": now.addingTimeInterval(-20),
                "S2": now.addingTimeInterval(-61)], now: now)
        XCTAssertEqual(Array(batch.prefix(3)), ["AAPL", "S0", "S2"])
        XCTAssertEqual(batch.count, 16)
        XCTAssertEqual(batch[3], "S16")
        XCTAssertEqual(Set(batch).count, batch.count)
    }

    func testRetainedSignalSymbolsAreRecheckedWhileRankedPoolContinues() {
        let symbols = ["A", "B", "C", "D", "E"]
        let now = Date(timeIntervalSince1970: 10_000)
        let batch = MarketRadarScanner.candleBatch(symbols, processed: ["A", "B", "E"],
            prioritySymbol: nil, retainedSymbols: ["D", "E"], discoveryPriority: ["A", "B"],
            lastScannedAt: ["D": now.addingTimeInterval(-61),
                            "E": now.addingTimeInterval(-20)], now: now)
        XCTAssertEqual(batch.first, "D")
        XCTAssertTrue(batch.contains("C"))
        XCTAssertFalse(batch.contains("E"))
    }

    func testNewDropJumpsTheQueueAndRepeatsLeaveRoomForTwelvePendingSymbols() {
        let symbols = (0..<40).map { "S\($0)" }
        let processed = Set(symbols.prefix(16))
        let batch = MarketRadarScanner.candleBatch(symbols, processed: processed,
            prioritySymbol: "S0", discoveryPriority: Array(symbols.prefix(12)),
            urgentSymbols: ["S39"], lastScannedAt: [:], now: Date())

        XCTAssertEqual(batch.first, "S39")
        XCTAssertEqual(batch.count, 16)
        XCTAssertEqual(batch.filter { !processed.contains($0) }.count, 12)
    }

    func testKnownListingsShareOneSlotAndShortDropChoosesItsOwnVenue() {
        let identities = ["NBIS": "NL0009805522", "YDX.DE": "NL0009805522"]
        let ranked = ["NBIS", "YDX.DE"] + (0..<260).map { "S\($0)" }
        let pool = RadarScanPool.withRetainedSymbols([], ranked: ranked, watchlist: ["NBIS"],
                                                      drops: ["YDX.DE"], instrumentISINs: identities)

        XCTAssertEqual(pool.count, RadarScanPool.maximumSymbols)
        XCTAssertEqual(pool.first, "YDX.DE")
        XCTAssertFalse(pool.contains("NBIS"))
        XCTAssertTrue(pool.contains("S253"))
    }

    func testFundamentalsDoNotJumpDiscoveryLanesOrMarketPeerGroups() {
        let pool = RadarScanPool.prioritizedSymbols(
            activeUS: ["A", "B", "C", "D", "E"], activeGerman: ["SAP.DE"], strongUS: ["RISE"],
            volatileUS: ["VOL"], volatileGerman: [], germanOpen: true, usOpen: true,
            fcfYields: ["B": 0.02, "E": 1, "VOL": 1]
        )

        XCTAssertEqual(pool, ["RISE", "B", "SAP.DE", "A", "C", "D", "E", "VOL"])
    }

    func testYahooRateLimitDoesNotRetryAlternateHost() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [YahooRateLimitURLProtocol.self]
        let session = URLSession(configuration: configuration)
        YahooRateLimitURLProtocol.reset()

        do {
            _ = try await YahooRadarSource(session: session).minuteBars(symbol: "AAPL")
            XCTFail("Expected HTTP 429 to stop Yahoo requests")
        } catch RadarSourceError.rateLimited {
            XCTAssertEqual(YahooRateLimitURLProtocol.requestCount, 1)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testYahooMostActiveSelectionRequiresEquitiesWithVolume() {
        let quotes: [[String: Any]] = [
            ["symbol": "LOW", "quoteType": "EQUITY", "regularMarketVolume": 30_000,
             "regularMarketPrice": 100, "exchange": "NMS", "currency": "USD"],
            ["symbol": "HIGH", "quoteType": "EQUITY", "regularMarketVolume": 100_000,
             "regularMarketPrice": 100, "exchange": "NMS", "currency": "USD"],
            ["symbol": "FUND", "quoteType": "ETF", "regularMarketVolume": 1_000_000,
             "regularMarketPrice": 100, "exchange": "NMS", "currency": "USD"],
            ["symbol": "ZERO", "quoteType": "EQUITY", "regularMarketVolume": 0,
             "regularMarketPrice": 100, "exchange": "NMS", "currency": "USD"],
            ["symbol": "HIGH", "quoteType": "EQUITY", "regularMarketVolume": 100_000,
             "regularMarketPrice": 100, "exchange": "NMS", "currency": "USD"]
        ]
        XCTAssertEqual(YahooRadarSource.activeSymbols(in: quotes, limit: 3), ["HIGH", "LOW"])
    }

    func testYahooCandidatesRejectOtherMarketsAndIlliquidShares() {
        let quotes: [[String: Any]] = [
            ["symbol": "SAP.DE", "shortName": "SAP SE", "quoteType": "EQUITY",
             "regularMarketPrice": 250, "regularMarketVolume": 20_000,
             "exchange": "GER", "currency": "EUR"],
            ["symbol": "SHOP.TO", "shortName": "Shopify Inc.", "quoteType": "EQUITY",
             "regularMarketPrice": 100, "regularMarketVolume": 500_000,
             "exchange": "TOR", "currency": "CAD"],
            ["symbol": "THIN", "shortName": "Thin Inc.", "quoteType": "EQUITY",
             "regularMarketPrice": 10, "regularMarketVolume": 1_000,
             "exchange": "NMS", "currency": "USD"],
            ["symbol": "AAPL", "shortName": "Apple Inc.", "quoteType": "EQUITY",
             "regularMarketPrice": 200, "regularMarketVolume": 50_000,
             "exchange": "NMS", "currency": "USD"],
            ["symbol": "ADR", "shortName": "Foreign Depositary Receipt", "quoteType": "EQUITY",
             "regularMarketPrice": 80, "regularMarketVolume": 40_000,
             "exchange": "NMS", "currency": "USD", "country": "CA"]
        ]
        XCTAssertEqual(YahooRadarSource.activeSymbols(in: quotes, limit: 10), ["AAPL", "ADR", "SAP.DE"])
    }

    func testGermanTraderFoxCandidatesBecomeYahooSymbolsAndRejectStaleRows() throws {
        let now: Int64 = 1_800_000_000
        let html = """
        <script>var equities = {
          "1":{"active":"Y","currency":"EUR","symbol":"SAP","name":"SAP SE","v":250,"p":5,"t":1800000000},
          "2":{"active":"Y","currency":"EUR","symbol":"SIE","name":"Siemens AG","v":220,"p":3,"t":1800000000},
          "3":{"active":"Y","currency":"USD","symbol":"AAPL","name":"Apple Inc.","v":200,"p":8,"t":1800000000},
          "4":{"active":"Y","currency":"EUR","symbol":"OLD","name":"Old SE","v":25,"p":9,"t":1700000000},
          "5":{"active":"N","currency":"EUR","symbol":"OFF","name":"Inactive AG","v":40,"p":7,"t":1800000000}
        };</script>
        """
        XCTAssertEqual(
            try TraderFoxRadarSource.decodeGermanCandidates(html, limit: 10, nowSeconds: now)
                .map(\.symbol),
            ["SAP.DE", "SIE.DE"]
        )
    }

    func testGermanMarketSessionUsesBerlinWeekdaysAndXetraHours() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        func date(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 11, day: day,
                                               hour: hour, minute: minute))!
        }

        XCTAssertTrue(GermanMarketSession.isOpen(at: date(5, 9, 0)))
        XCTAssertTrue(GermanMarketSession.isOpen(at: date(5, 17, 29)))
        XCTAssertFalse(GermanMarketSession.isOpen(at: date(5, 8, 59)))
        XCTAssertFalse(GermanMarketSession.isOpen(at: date(5, 17, 30)))
        XCTAssertFalse(GermanMarketSession.isOpen(at: date(7, 12, 0)))
    }

    func testYahooBarDecoderSkipsIncompleteCandles() throws {
        let root: [String: Any] = ["chart": ["result": [[
            "meta": ["currency": "USD"],
            "timestamp": [120, 180],
            "indicators": ["quote": [[
                "open": [10.0, NSNull()], "high": [11.0, 11.0],
                "low": [9.0, 9.0], "close": [10.5, 10.5],
                "volume": [100, 0]
            ]]]
        ]]]]
        let bars = try YahooRadarSource.decodeBars(root, symbol: "AAPL")
        XCTAssertEqual(bars.count, 1)
        XCTAssertEqual(bars.first?.minuteEpochSeconds, 120)
        XCTAssertEqual(bars.first?.currency, "USD")
        // Currency is now accepted from Yahoo metadata and stored on the bar,
        // rather than rejected when it differs from the symbol-suffix default.
        var differentCurrency = root
        var chart = differentCurrency["chart"] as! [String: Any]
        var results = chart["result"] as! [[String: Any]]
        results[0]["meta"] = ["currency": "EUR"]
        chart["result"] = results
        differentCurrency["chart"] = chart
        let eurBars = try YahooRadarSource.decodeBars(differentCurrency, symbol: "AAPL")
        XCTAssertEqual(eurBars.count, 1)
        XCTAssertEqual(eurBars.first?.currency, "EUR")
        XCTAssertEqual(try YahooRadarSource.decodeBars(differentCurrency, symbol: "SAP.DE").count, 1)
    }

    func testTraderFoxFiltersStaleAndInactiveRows() throws {
        let now: Int64 = 1_800_000_000
        let html = """
        <script>var equities = {
          "1":{"active":"Y","currency":"USD","symbol":"AAPL","v":200,"p":2.5,"t":1800000000},
          "2":{"active":"N","currency":"USD","symbol":"OFF","v":20,"p":7,"t":1800000000},
          "3":{"active":"Y","currency":"USD","symbol":"OLD","v":20,"p":8,"t":1700000000}
        };</script>
        """
        XCTAssertEqual(try TraderFoxRadarSource.decode(html, limit: 10, nowSeconds: now), ["AAPL"])
    }
}

private final class YahooRateLimitURLProtocol: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var count = 0

    static var requestCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    static func reset() {
        lock.lock()
        defer { lock.unlock() }
        count = 0
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self.count += 1
        Self.lock.unlock()
        let response = HTTPURLResponse(url: request.url!, statusCode: 429,
                                       httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data())
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
