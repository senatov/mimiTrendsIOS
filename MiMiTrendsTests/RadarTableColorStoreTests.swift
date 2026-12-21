import SwiftUI
import XCTest
@testable import MiMiTrends

@MainActor
final class RadarTableColorStoreTests: XCTestCase {
    func testDefaultRadarTextHasContrastOnAlternatingRows() throws {
        for dark in [false, true] {
            let ink = RadarTextPalette(dark: dark)
            for color in [ink.blue, ink.rise, ink.fall, ink.orange, ink.purple, ink.secondary] {
                let hex = try XCTUnwrap(RadarColorHex.hex(color))
                let rgb = try XCTUnwrap(Int(hex, radix: 16))
                let channels = [16, 8, 0].map { shift in
                    let c = Double((rgb >> shift) & 255) / 255
                    return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
                }
                let luminance = channels[0] * 0.2126 + channels[1] * 0.7152 + channels[2] * 0.0722
                let contrast = dark ? (luminance + 0.05) / 0.08 : 0.95 / (luminance + 0.05)
                XCTAssertGreaterThanOrEqual(contrast, 4.5, hex)
            }
        }
    }

    func testOverridePersistsAndResetRestoresAppearanceDefaults() throws {
        let suite = "radar-table-colors-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = RadarTableColorStore(defaults: defaults)
        XCTAssertEqual(RadarColorHex.hex(first.color(.grid, dark: false)),
                       RadarTableColorRole.grid.defaultHexLight)
        XCTAssertEqual(RadarColorHex.hex(first.color(.headerFill, dark: true)),
                       RadarTableColorRole.headerFill.defaultHexDark)

        first.set(try XCTUnwrap(RadarColorHex.color("A1B2C3")), for: .grid)
        XCTAssertTrue(first.isCustomized(.grid))
        let restored = RadarTableColorStore(defaults: defaults)
        XCTAssertEqual(RadarColorHex.hex(restored.color(.grid, dark: false)), "A1B2C3")
        XCTAssertEqual(RadarColorHex.hex(restored.color(.grid, dark: true)), "A1B2C3")

        restored.reset(.grid)
        XCTAssertFalse(restored.isCustomized(.grid))
        XCTAssertNil(defaults.string(forKey: RadarTableColorRole.grid.key))
        XCTAssertEqual(RadarColorHex.hex(restored.color(.grid, dark: false)),
                       RadarTableColorRole.grid.defaultHexLight)
    }

    func testInvalidStoredColorFallsBackToDefault() throws {
        let suite = "radar-table-colors-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("not-a-color", forKey: RadarTableColorRole.headerText.key)
        let colors = RadarTableColorStore(defaults: defaults)
        XCTAssertFalse(colors.isCustomized(.headerText))
        XCTAssertEqual(RadarColorHex.hex(colors.color(.headerText, dark: false)),
                       RadarTableColorRole.headerText.defaultHexLight)
    }
}
