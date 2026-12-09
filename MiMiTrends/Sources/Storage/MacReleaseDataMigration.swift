#if os(macOS) && DEVELOPER_ID_DMG
import Foundation
import SQLite3

actor MacReleaseDataMigration {
    static let shared = MacReleaseDataMigration()
    private static let databaseNames = [
        "mimitrends-broker-trades.db", "mimitrends-watchlist.db",
        "mimitrends-native.db", "mimitrends-signals.db",
        "mimitrends-quotes.db", "mimitrends-company-metadata.db"
    ]

    func run() throws {
        let files = FileManager.default
        let destination = try AppDataDirectory.applicationSupport()
        guard !files.fileExists(atPath: destination.path) else { return }
        guard let bundleID = Bundle.main.bundleIdentifier else { throw MigrationError.bundleIdentifier }

        let library = files.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/\(bundleID)/Data/Library", isDirectory: true)
        let staging = destination.deletingLastPathComponent()
            .appendingPathComponent(".mimitrends-migration-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: staging) }

        let source = library.appendingPathComponent("Application Support", isDirectory: true)
        let names = try contents(of: source)
        for name in Self.databaseNames where names.contains(name) {
            try backup(source.appendingPathComponent(name), to: staging.appendingPathComponent(name))
        }
        let cacheNames = names.filter {
            $0 == "mimitrends-trade-symbols.json" || $0 == "mimitrends-radar-candidates" ||
                ($0.hasPrefix("discovery-") && $0.hasSuffix(".json"))
        }
        for name in cacheNames {
            try files.copyItem(at: source.appendingPathComponent(name), to: staging.appendingPathComponent(name))
        }

        let preferences = library.appendingPathComponent("Preferences", isDirectory: true)
        let plist = "\(bundleID).plist"
        if try contents(of: preferences).contains(plist) {
            let data = try Data(contentsOf: preferences.appendingPathComponent(plist))
            let values = try PropertyListSerialization.propertyList(from: data, format: nil)
            guard let stored = values as? [String: Any] else { throw MigrationError.preferences }
            var preferences = UserDefaults.standard.persistentDomain(forName: bundleID) ?? [:]
            preferences.merge(stored) { _, sandboxed in sandboxed }
            UserDefaults.standard.setPersistentDomain(preferences, forName: bundleID)
        }
        try files.moveItem(at: staging, to: destination)
    }

    private func contents(of directory: URL) throws -> [String] {
        do {
            return try FileManager.default.contentsOfDirectory(atPath: directory.path)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return []
        }
    }

    private func backup(_ source: URL, to destination: URL) throws {
        var input: OpaquePointer?
        var output: OpaquePointer?
        defer {
            sqlite3_close(output)
            sqlite3_close(input)
        }
        guard sqlite3_open_v2(source.path, &input, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              sqlite3_open_v2(destination.path, &output, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK,
              let copy = sqlite3_backup_init(output, "main", input, "main") else {
            throw MigrationError.database(source.lastPathComponent)
        }
        sqlite3_busy_timeout(input, 2_000)
        sqlite3_busy_timeout(output, 2_000)
        let copied = sqlite3_backup_step(copy, -1)
        let finished = sqlite3_backup_finish(copy)
        guard copied == SQLITE_DONE, finished == SQLITE_OK else {
            throw MigrationError.database(source.lastPathComponent)
        }
    }

    private enum MigrationError: LocalizedError {
        case bundleIdentifier
        case preferences
        case database(String)

        var errorDescription: String? {
            switch self {
            case .bundleIdentifier: "The application bundle has no identifier."
            case .preferences: "The previous preferences file could not be read."
            case .database(let name): "Could not migrate \(name). Quit the previous version and try again."
            }
        }
    }
}
#endif
