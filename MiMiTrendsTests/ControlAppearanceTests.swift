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

    func testAutomaticTextContrastsWithSavedButtonBackground() throws {
        let lightBackground = try XCTUnwrap(ControlAppearance.contrastingTextColor(for: "FFFFFF"))
        let darkBackground = try XCTUnwrap(ControlAppearance.contrastingTextColor(for: "172B48"))
        XCTAssertEqual(RadarColorHex.hex(lightBackground), "000000")
        XCTAssertEqual(RadarColorHex.hex(darkBackground), "FFFFFF")
        XCTAssertNil(ControlAppearance.contrastingTextColor(for: "invalid"))
    }
}
