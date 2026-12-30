import XCTest
@testable import MiMiTrends

final class EIXInstrumentSourceTests: XCTestCase {
    func testWeekendUsesCompleteCacheUntilBerlinMonday() throws {
        let sunday = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-20T22:59:00Z"))
        XCTAssertFalse(EIXInstrumentSource.shouldRefresh(at: sunday, cachedCount: 16457))
        XCTAssertTrue(EIXInstrumentSource.shouldRefresh(at: sunday, cachedCount: 0))
        XCTAssertTrue(EIXInstrumentSource.shouldRefresh(at: sunday.addingTimeInterval(60), cachedCount: 16457))
    }

    func testOpeningFileUsesFirstSnapshotOnNewestDay() {
        let keys = [
            "pretrade/2026-11-16/Pretrade.1794866700000.csv.gz",
            "pretrade/2026-11-17/Pretrade.1794891900000.csv.gz",
            "pretrade/2026-11-17/Pretrade.1794891600000.csv.gz"
        ]
        XCTAssertEqual(EIXInstrumentSource.openingFile(in: keys), keys[2])
    }

    func testPretradeISINsAndCandidateReplacement() {
        // Constructed rows; no downloaded EIX snapshot or actual bid quantity.
        let csv = Data("Trading day & Trading time UTC,Instrument Identifier,Bid Quantity\n2026-11-17T06:00:00Z,US0378331005,100\n2026-11-17T06:00:00Z,DE0007164600,100\n".utf8)
        let available = EIXInstrumentSource.parseISINs(csv)
        let candidates = [
            RadarCompanyCandidate(symbol: "ERAS", name: "Erasca", isin: "US29479A1088"),
            RadarCompanyCandidate(symbol: "AAPL", name: "Apple", isin: "US0378331005"),
            RadarCompanyCandidate(symbol: "UNKNOWN", name: "Unknown"),
            RadarCompanyCandidate(symbol: "SAP.DE", name: "SAP", isin: "DE0007164600")
        ]
        let eligible = MarketRadarScanner.eixCandidates(candidates, availableISINs: available)
        XCTAssertEqual(eligible.map(\.symbol), ["AAPL", "SAP.DE"])
        XCTAssertFalse(available.contains("US29479A1088"))
    }

    func testHTMLCandidatesUseUnambiguousISINsAndStillRequireEIXMembership() {
        let candidates = ["SAP.DE", "NBIS", "UNKNOWN", "CONFLICT"].map {
            RadarCompanyCandidate(symbol: $0, name: "HTML name")
        }
        let known = [
            RadarCompanyCandidate(symbol: "SAP.DE", name: "SAP SE", isin: "DE0007164600"),
            RadarCompanyCandidate(symbol: "NBIS", name: "Nebius", isin: "NL0009805522"),
            RadarCompanyCandidate(symbol: "CONFLICT", name: "First", isin: "US0378331005"),
            RadarCompanyCandidate(symbol: "CONFLICT", name: "Second", isin: "US1912161007")
        ]

        let recovered = MarketRadarScanner.recoverMissingISINs(candidates, from: known)
        XCTAssertEqual(recovered.map(\.isin), ["DE0007164600", "NL0009805522", nil, nil])
        let eligible = MarketRadarScanner.eixCandidates(
            recovered, availableISINs: ["DE0007164600", "US0378331005", "US1912161007"]
        )
        XCTAssertEqual(eligible.map(\.symbol), ["SAP.DE"])
        XCTAssertEqual(eligible.first?.name, "HTML name")
    }

    func testSmallerValidPretradeSetIsAccepted() throws {
        let observed = Set((0..<3_579).map { String(format: "US%010d", $0) })
        XCTAssertEqual(try EIXInstrumentSource.validate(observed), observed)
        let truncated = Set((0..<999).map { String(format: "US%010d", $0) })
        XCTAssertThrowsError(try EIXInstrumentSource.validate(truncated)) { error in
            guard case EIXSourceError.incompleteFile(count: 999) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testInsiderFilterUsesFullDirectoryAndFailsClosed() {
        let mappings = [
            "SMALL": "US0000000001",
            "BRK-B": "US0000000002",
            "SAP-DE": "DE0000000003",
            "UNSUPPORTED": "US0000000004"
        ]
        let supported = RadarInsiderEIXFilter.supportedSymbols(
            symbolISINs: mappings,
            availableISINs: ["US0000000001", "US0000000002", "DE0000000003"]
        )
        XCTAssertEqual(supported, ["SMALL", "BRK-B", "SAP-DE"])
        XCTAssertTrue(RadarInsiderEIXFilter.isSupported(" brk.b ", supported: supported))
        XCTAssertFalse(RadarInsiderEIXFilter.isSupported("UNSUPPORTED", supported: supported))
        XCTAssertFalse(RadarInsiderEIXFilter.isSupported("UNKNOWN", supported: supported))
        XCTAssertFalse(RadarInsiderEIXFilter.isSupported("SAP", supported: supported))
        XCTAssertTrue(RadarInsiderEIXFilter.supportedSymbols(
            symbolISINs: mappings, availableISINs: []
        ).isEmpty)
        XCTAssertTrue(RadarInsiderEIXFilter.supportedSymbols(
            symbolISINs: [:], availableISINs: ["US0000000001"]
        ).isEmpty)
    }

    func testListingMappingsDropConflictsAndHonorBrokerOverride() {
        var german = TradingViewVolatilitySource.ListingDirectory()
        german.symbolsByISIN = ["DE0000000001": "SAP.DE", "US0000000001": "DUP"]
        var us = TradingViewVolatilitySource.ListingDirectory()
        us.symbolsByISIN = ["US0000000002": "DUP", "US0000000003": "ORCL"]
        let mappings = TradeHistoryWatchlist.listingMappings(german: german, us: us, brokerSymbols: [:])
        XCTAssertEqual(mappings["SAP-DE"], "DE0000000001")
        XCTAssertEqual(mappings["ORCL"], "US0000000003")
        XCTAssertNil(mappings["DUP"])
        let overridden = TradeHistoryWatchlist.listingMappings(
            german: german, us: us, brokerSymbols: ["US0000000002": "DUP"]
        )
        XCTAssertEqual(overridden["DUP"], "US0000000002")
        let brokerOnly = TradeHistoryWatchlist.listingMappings(
            german: TradingViewVolatilitySource.ListingDirectory(),
            us: TradingViewVolatilitySource.ListingDirectory(),
            brokerSymbols: ["US0000000003": "ORCL"]
        )
        XCTAssertTrue(brokerOnly.isEmpty)
    }

    func testGzipBoundaryTruncationAndPlainInput() throws {
        // Constructed gzip fixture: first ISIN crosses the 64 KiB boundary. Last row has no newline.
        let compressed = try XCTUnwrap(Data(base64Encoded: "H4sIAAAAAAAA/+3BwQ2AIAAEsL+Jm/A4goID6ATGxFEY30FsOycAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD/Vp47bRyt1WQvNevylvNKMmrfelLqB1xXPHIcAAEA"))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try compressed.write(to: file)
        XCTAssertEqual(try EIXInstrumentSource.parseGzip(file), ["US0378331005", "DE0007164600"])
        try compressed.dropLast(4).write(to: file)
        XCTAssertThrowsError(try EIXInstrumentSource.parseGzip(file))
        try Data("X,US0378331005,1".utf8).write(to: file)
        XCTAssertThrowsError(try EIXInstrumentSource.parseGzip(file))
    }
}
