import Foundation
import XCTest
@testable import MiMiTrends

final class RadarScanPreferencesTests: XCTestCase {
    func testRapidDropDefaultsAreAvailableWithoutSavedPreferences() {
        let defaults = UserDefaults(suiteName: "RadarScanPreferencesTests.\(UUID().uuidString)")!
        let settings = RadarScanPreferencesStore.load(from: defaults)

        XCTAssertEqual(settings.crashPercent, 0.2)
        XCTAssertEqual(settings.sustainedCrashPercent, 2.0)
        XCTAssertEqual(settings.risePercent, 0.2)
        XCTAssertEqual(settings.sustainedMovePercent, 0.7)
        XCTAssertEqual(settings.sustainedMoveWindowMinutes, 60)
        XCTAssertEqual(settings.smoothRiseMaximumPullbackPercent, 0.75)
        XCTAssertEqual(settings.sustainedMoveMinimumTurnover, 10_000_000)
    }

    func testLegacyRapidDropDefaultsMigrateAndKeepOtherPreferences() throws {
        let suite = "RadarScanPreferencesTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var legacy = RadarScanPreferences()
        legacy.crashPercent = RadarScanThresholdDefaults.legacyShortDropPercent
        legacy.sustainedCrashPercent = RadarScanThresholdDefaults.legacySustainedDropPercent
        legacy.risePercent = 1.25
        defaults.set(try JSONEncoder().encode(legacy), forKey: RadarScanPreferencesStore.key)

        let restored = RadarScanPreferencesStore.load(from: defaults)

        XCTAssertEqual(restored.crashPercent, 0.2)
        XCTAssertEqual(restored.sustainedCrashPercent, 2.0)
        XCTAssertEqual(restored.risePercent, 1.25)
        XCTAssertEqual(RadarScanPreferencesStore.load(from: defaults), restored)
    }

    func testPreviousDefaultProfileMigratesWithoutResettingCustomValues() throws {
        let suite = "RadarScanPreferencesTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var previous = RadarScanPreferences()
        previous.crashPercent = 1.0
        previous.sustainedCrashPercent = 1.5
        previous.risePercent = 0.8
        previous.sustainedMovePercent = 0.8
        previous.sustainedMoveWindowMinutes = 180
        previous.minimumPrice = 12
        defaults.set(try JSONEncoder().encode(previous), forKey: RadarScanPreferencesStore.key)
        defaults.set(true, forKey: "radar.scanPreferences.rapidDropDefaultsMigrated.v1")

        let migrated = RadarScanPreferencesStore.load(from: defaults)
        XCTAssertEqual(migrated.crashPercent, 0.2)
        XCTAssertEqual(migrated.sustainedCrashPercent, 2.0)
        XCTAssertEqual(migrated.risePercent, 0.2)
        XCTAssertEqual(migrated.sustainedMovePercent, 0.7)
        XCTAssertEqual(migrated.sustainedMoveWindowMinutes, 60)
        XCTAssertEqual(migrated.minimumPrice, 12)
    }

    func testAdaptiveMigrationPreservesCustomTrendAndNewEdits() throws {
        let suite = "RadarScanPreferencesTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var previous = RadarScanPreferences()
        previous.crashPercent = 0.4
        previous.risePercent = 0.8
        previous.sustainedMovePercent = 1.3
        previous.sustainedMoveWindowMinutes = 120
        defaults.set(try JSONEncoder().encode(previous), forKey: RadarScanPreferencesStore.key)
        var expected = previous
        expected.risePercent = 0.2
        XCTAssertEqual(RadarScanPreferencesStore.load(from: defaults), expected)
        try RadarScanPreferencesStore.save(previous, to: defaults)
        XCTAssertEqual(RadarScanPreferencesStore.load(from: defaults), previous)
    }

    func testSettingsRoundTripAndBounds() throws {
        let suite = "RadarScanPreferencesTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var settings = RadarScanPreferences()
        settings.risePercent = 1.35
        settings.crashWindowMinutes = 999
        settings.minimumTurnover = .infinity

        try RadarScanPreferencesStore.save(settings, to: defaults)
        let restored = RadarScanPreferencesStore.load(from: defaults)

        XCTAssertEqual(restored.risePercent, 1.35)
        XCTAssertEqual(restored.crashWindowMinutes, 15)
        XCTAssertEqual(restored.minimumTurnover, 250_000)
    }

    func testQuickMoveMigrationPreservesCustomThresholds() throws {
        let suite = "RadarScanPreferencesTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var previous = RadarScanPreferences()
        previous.crashPercent = 2.0
        previous.sustainedCrashPercent = 3.5
        previous.risePercent = 1.4
        defaults.set(try JSONEncoder().encode(previous), forKey: RadarScanPreferencesStore.key)
        defaults.set(true, forKey: "radar.scanPreferences.rapidDropDefaultsMigrated.v1")
        defaults.set(true, forKey: "radar.scanPreferences.movementProfileMigrated.v1")
        let migrated = RadarScanPreferencesStore.load(from: defaults)
        XCTAssertEqual(migrated.crashPercent, 0.2)
        XCTAssertEqual(migrated.sustainedCrashPercent, 2.0)
        XCTAssertEqual(migrated.risePercent, 1.4)
        XCTAssertEqual(RadarScanPreferencesStore.load(from: defaults), migrated)
    }
}
