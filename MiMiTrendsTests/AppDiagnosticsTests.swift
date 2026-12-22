import Foundation
import XCTest
@testable import MiMiTrends

final class AppDiagnosticsTests: XCTestCase {
    func testDefaultLogUsesTemporaryStorage() throws {
        let url = try XCTUnwrap(AppDiagnostics.shared.fileURL())
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("mimiTrendsiOS.log")
        #if os(macOS)
        let macLog = URL(fileURLWithPath: "/tmp/mimiTrendsiOS-\(getuid())/mimiTrendsiOS.log")
        XCTAssertTrue(url == macLog || url == temporary, url.path)
        #else
        XCTAssertEqual(url, temporary)
        #endif
    }

    func testHTTPAggregationKeepsSlowFailuresAndVerboseEvents() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let log = AppDiagnostics(preferredURL: url)
        for ms in [1, 999, 1000, 3000] {
            log.recordResponse(host: "a.test", status: 200, bytes: 42, elapsedMs: ms,
                               verbose: false, details: "elapsedMs=\(ms)")
        }
        log.recordResponse(host: "b.test", status: 204, bytes: 0, elapsedMs: 2, verbose: false, details: "hidden")
        log.recordResponse(host: "a.test", status: 403, bytes: 0, elapsedMs: 5, verbose: false, details: "status=403")
        log.recordResponse(host: "a.test", status: 200, bytes: 5, elapsedMs: 5, verbose: true, details: "trace")
        log.flushHTTPSummary()
        log.flushHTTPSummary()
        XCTAssertEqual(log.fileURL(), url)
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 6)
        XCTAssertTrue(lines.allSatisfy { $0.prefix(24).hasSuffix("Z") })
        for expected in ["host=a.test count=2 bytes=84 meanMs=500 maxMs=999", "host=b.test count=1 bytes=0 meanMs=2 maxMs=2",
                         "INFO [HTTP] request-finish elapsedMs=1000", "WARN [HTTP] request-finish elapsedMs=3000",
                         "WARN [HTTP] request-finish status=403", "INFO [HTTP] request-finish trace"] {
            XCTAssertTrue(lines.contains { $0.hasSuffix(expected) }, expected)
        }
        XCTAssertEqual(AppDiagnostics.milliseconds(.seconds(2) + .microseconds(456789)), 2456)
    }

    func testProcessFootprintIsAvailable() {
        XCTAssertGreaterThan(AppDiagnostics.footprintMiB(), 0)
    }

    func testWritesTimestampedDiagnosticEventsToRequestedFile() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("diagnostics-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appendingPathComponent("events.log")
        let diagnostics = AppDiagnostics(preferredURL: url)
        diagnostics.record(.warning, "Charts", "load-complete", "symbol=ORCL bars=0")

        XCTAssertEqual(diagnostics.fileURL(), url)
        let contents = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(contents.contains("WARN [Charts] load-complete symbol=ORCL bars=0"))
    }

    func testRecreatesRemovedLogWithoutLosingNextEvent() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let log = AppDiagnostics(preferredURL: url)
        XCTAssertEqual(log.fileURL(), url)
        try FileManager.default.removeItem(at: url)
        log.record(.info, "Test", "after-cleanup")
        XCTAssertEqual(log.fileURL(), url)
        XCTAssertTrue(try String(contentsOf: url, encoding: .utf8).contains("after-cleanup"))
    }

    func testRotatesFileAtConfiguredSize() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("diagnostics-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appendingPathComponent("events.log")
        let diagnostics = AppDiagnostics(preferredURL: url, maximumBytes: 110)
        diagnostics.record(.info, "Test", "first", String(repeating: "a", count: 60))
        diagnostics.record(.info, "Test", "second", String(repeating: "b", count: 60))
        _ = diagnostics.fileURL()

        let current = try String(contentsOf: url, encoding: .utf8)
        let previous = try String(contentsOf: directory.appendingPathComponent("events.previous.log"),
                                  encoding: .utf8)
        XCTAssertTrue(previous.contains("[Test] first"))
        XCTAssertTrue(current.contains("[Test] second"))
    }
}
