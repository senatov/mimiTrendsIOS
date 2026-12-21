#if os(macOS)
import XCTest
@testable import MiMiTrends

final class ProcessResourceSamplerTests: XCTestCase {
    func testOwnProcessMetricsAreAvailable() {
        let sample = ProcessResourceSampler.memory()
        let threads = ProcessResourceSampler.threads()
        XCTAssertGreaterThan(sample.footprintBytes, 0)
        XCTAssertEqual(sample.threadCount, 0)
        XCTAssertEqual(threads.footprintBytes, 0)
        XCTAssertGreaterThan(threads.threadCount, 0)
        XCTAssertLessThanOrEqual(sample.compressedBytes, sample.footprintBytes)
    }
    func testResourceOptionsRoundTripAndIndependentVisibility() throws {
        var options = ResourceOptions()
        XCTAssertEqual(options.memory.samplingInterval, 5)
        XCTAssertEqual(options.threads.samplingInterval, 10)
        options.memory.visible = false
        options.threads.interval = 1.5
        options.threads.line = "012CE5"
        options.threads.valueSize = 30
        options.threads.captionSize = 13
        let saved = try JSONEncoder().encode(options)
        let restored = try JSONDecoder().decode(ResourceOptions.self, from: saved)
        XCTAssertEqual(restored, options)
        XCTAssertNil(restored.memory.samplingInterval)
        XCTAssertEqual(restored.threads.samplingInterval, 1.5)
        XCTAssertEqual(restored.reservedHeight, 65)
        options.threads.visible = false
        XCTAssertNil(options.threads.samplingInterval)
        XCTAssertEqual(options.reservedHeight, 0)
        options.memory = ResourceOptions().memory
        XCTAssertEqual(options.reservedHeight, 62)
        XCTAssertFalse(options.threads.visible)
    }
}
#endif
