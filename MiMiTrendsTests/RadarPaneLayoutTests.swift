import XCTest
import SwiftUI
@testable import MiMiTrends

final class RadarPaneLayoutTests: XCTestCase {
    func testSourceDrawerLeavesSignalSpaceOnIPad() {
        XCTAssertEqual(RadarPaneLayout.sourceDrawerWidth(totalWidth: 834), 510)
        XCTAssertEqual(RadarPaneLayout.signalWidth(totalWidth: 834, sourcesOpen: false), 834)
        XCTAssertEqual(RadarPaneLayout.signalWidth(totalWidth: 834, sourcesOpen: true), 318)
        XCTAssertGreaterThan(RadarPaneLayout.signalWidth(totalWidth: 1_194, sourcesOpen: true), 650)
    }

    func testNarrowWindowUsesSourceSheetInsteadOfInlineDrawer() {
        XCTAssertLessThan(600, RadarPaneLayout.minimumInlineSourceWidth)
        XCTAssertGreaterThanOrEqual(834, RadarPaneLayout.minimumInlineSourceWidth)
    }

    func testSourcesDividerMovesInDragDirectionAndKeepsBothPanesVisible() {
        let available: CGFloat = 490
        XCTAssertEqual(RadarPaneLayout.sourcesHeight(availableHeight: available, ratio: -1), 170)
        XCTAssertEqual(RadarPaneLayout.sourcesHeight(availableHeight: available, ratio: -1, offset: 45), 215)
        XCTAssertEqual(RadarPaneLayout.sourcesHeight(availableHeight: available, ratio: -1, offset: -45), 125)
        XCTAssertEqual(RadarPaneLayout.sourcesHeight(availableHeight: available, ratio: -1, offset: -500), 78)
        XCTAssertEqual(RadarPaneLayout.sourcesHeight(availableHeight: available, ratio: -1, offset: 500), 300)
    }

    func testSourcesDividerStartsAtTheVisiblePositionAfterWindowResize() {
        let available: CGFloat = 300
        XCTAssertEqual(RadarPaneLayout.sourcesHeight(availableHeight: available, ratio: 0.8), 110)
        XCTAssertEqual(RadarPaneLayout.sourcesHeight(availableHeight: available, ratio: 0.8, offset: -10), 100)
        XCTAssertFalse(RadarPaneLayout.canSplitSources(totalHeight: 250))
    }

    func testWidePanelsAndChartFitShortIPadWorkspace() {
        let totalHeight: CGFloat = 350
        let panels = RadarPaneLayout.wideTopHeight(totalHeight: totalHeight, ratio: 0.62)

        XCTAssertGreaterThanOrEqual(panels, 180)
        XCTAssertGreaterThanOrEqual(totalHeight - RadarPaneLayout.handleSize - panels, 100)
    }

    func testDraggedAndRestoredHeightRatiosAreClamped() {
        XCTAssertEqual(RadarPaneLayout.wideTopHeight(totalHeight: 500, ratio: -1), 180)
        XCTAssertEqual(RadarPaneLayout.wideTopHeight(totalHeight: 500, ratio: 2), 386)
        XCTAssertEqual(RadarPaneLayout.wideTopHeight(totalHeight: 500, ratio: .nan), 301.32, accuracy: 0.01)
    }
}
