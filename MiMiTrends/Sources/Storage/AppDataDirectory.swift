import Foundation

enum AppDataDirectory {
    static func applicationSupport() throws -> URL {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        )
        #if os(macOS) && DEVELOPER_ID_DMG
        return support.appendingPathComponent("mimiTrendsiOS Data", isDirectory: true)
        #else
        return support
        #endif
    }
}
