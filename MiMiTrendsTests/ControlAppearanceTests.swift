import SwiftUI
import XCTest
@testable import MiMiTrends

final class ControlAppearanceTests: XCTestCase {
    @MainActor
    func testGlassActionsShareDimensionsWithinEachGroup() {
        func measure(_ title: String, width: CGFloat) -> CGSize {
            let button = TrendsActionButton(title: title, systemImage: "scope", glass: true, glassWidth: width) {}
                .fixedSize()
            #if os(macOS)
            return NSHostingView(rootView: button).fittingSize
            #else
            return UIHostingController(rootView: button).sizeThatFits(in: CGSize(width: 600, height: 100))
            #endif
        }
        for (width, labels) in [(GlassControlSize.chartWidth, ["Signal focus", "Full history", "Trades"]),
                                (GlassControlSize.toolbarWidth, ["Refresh", "Sources", "Watchlist"])] {
            let sizes = labels.map { measure($0, width: width) }
            for size in sizes {
                XCTAssertGreaterThanOrEqual(size.height, GlassControlSize.height)
                XCTAssertEqual(size, sizes[0])
            }
        }
    }

    @MainActor
    func testFocusActionKeepsItsSizeWithoutASignal() {
        func size(_ focused: Bool, available: Bool) -> CGSize {
            let button = RadarFocusButton(showingFocus: .constant(focused), available: available)
            #if os(macOS)
            return NSHostingView(rootView: button).fittingSize
            #else
            return UIHostingController(rootView: button).sizeThatFits(in: CGSize(width: 600, height: 100))
            #endif
        }
        let history = size(true, available: true)
        XCTAssertGreaterThanOrEqual(history.height, GlassControlSize.height)
        XCTAssertEqual(history, size(false, available: true))
        XCTAssertEqual(history, size(false, available: false))
        XCTAssertEqual(history, size(true, available: false))
    }

    func testAutomaticTextContrastsWithSavedButtonBackground() throws {
        let lightBackground = try XCTUnwrap(ControlAppearance.contrastingTextColor(for: "FFFFFF"))
        let darkBackground = try XCTUnwrap(ControlAppearance.contrastingTextColor(for: "172B48"))
        XCTAssertEqual(RadarColorHex.hex(lightBackground), "000000")
        XCTAssertEqual(RadarColorHex.hex(darkBackground), "FFFFFF")
        XCTAssertNil(ControlAppearance.contrastingTextColor(for: "invalid"))
    }
}

#if os(macOS)
extension ControlAppearanceTests {
    @MainActor
    func testResourceCardsBoundHistoryAndFitNarrowPanels() {
        let history = RadarResourceHistory()
        for index in 1...60 {
            history.record(ProcessResourceSample(footprintBytes: UInt64(80 + index % 20) * 1_048_576,
                                                 compressedBytes: 3 * 1_048_576, threadCount: 9 + index % 7),
                           sampleThreads: index.isMultiple(of: 2), delayed: index == 52)
        }
        XCTAssertEqual(history.memory.count, 24)
        XCTAssertEqual(history.threads.count, 24)
        XCTAssertEqual(history.footprint, "80 MB")
        XCTAssertEqual(history.compressed, "3 MB")
        XCTAssertEqual(history.threads.filter(\.wasDelayed).count, 1)
        for (width, height) in [(980.0, 54.0), (360.0, 48.0)] {
            let cards = RadarResourceFooter().environment(history).frame(width: width)
            let size = NSHostingView(rootView: cards).fittingSize
            XCTAssertEqual(size.width, width)
            XCTAssertEqual(size.height, height)
        }
    }
}
#endif
