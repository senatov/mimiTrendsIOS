import Foundation
import os
import Darwin

final class AppDiagnostics: @unchecked Sendable {
    static let shared = AppDiagnostics()

    static func footprintMiB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let capacity = Int(count)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : -1
    }

    static let verbose = ProcessInfo.processInfo.environment["MIMITRENDS_VERBOSE_LOG"] == "1"

    static func milliseconds(_ duration: Duration) -> Int {
        let parts = duration.components
        return Int(parts.seconds * 1_000 + parts.attoseconds / 1_000_000_000_000_000)
    }

    private struct HTTPStats {
        var count = 0
        var bytes = 0
        var totalMs = 0
        var maxMs = 0
    }

    // Only the diagnostics queue accesses these counters.
    private var summaryGeneration = 0
    private var fastResponses: [String: HTTPStats] = [:]

    func recordResponse(host: String, status: Int?, bytes: Int, elapsedMs: Int,
                        verbose: Bool = AppDiagnostics.verbose, details: @autoclosure () -> String) {
        guard !verbose, let status, (200..<300).contains(status), elapsedMs < 1_000 else {
            let warning = status == nil || (status ?? 0) >= 400 || elapsedMs >= 3_000
            record(warning ? .warning : .info, "HTTP", "request-finish", details())
            return
        }
        queue.async { [self] in
            if fastResponses.isEmpty {
                summaryGeneration &+= 1
                let generation = summaryGeneration
                queue.asyncAfter(deadline: .now() + 60) { [weak self] in
                    guard let self, self.summaryGeneration == generation else { return }
                    self.writeHTTPSummary()
                }
            }
            var stats = fastResponses[host] ?? HTTPStats()
            stats.count += 1
            stats.bytes += bytes
            stats.totalMs += elapsedMs
            stats.maxMs = max(stats.maxMs, elapsedMs)
            fastResponses[host] = stats
        }
    }

    func flushHTTPSummary() {
        queue.async { [self] in writeHTTPSummary() }
    }

    private func writeHTTPSummary() {
        for (host, stats) in fastResponses {
            append(consoleLine(.info, "HTTP", "fast-success",
                 "host=\(host) count=\(stats.count) bytes=\(stats.bytes) meanMs=\(stats.totalMs / stats.count) maxMs=\(stats.maxMs)"))
        }
        fastResponses.removeAll()
    }

    enum Level: String {
        case info = "INFO"
        case warning = "WARN"
        case error = "ERROR"
    }

    private let queue = DispatchQueue(label: "org.senatov.mimitrends.diagnostics", qos: .utility)
    private let console = Logger(subsystem: "org.senatov.mimitrends.apple", category: "Diagnostics")
    private let preferredURL: URL
    private var activeURL: URL?
    private let maximumBytes: Int

    init(preferredURL: URL? = nil, maximumBytes: Int = 4 * 1_024 * 1_024) {
        self.maximumBytes = maximumBytes
        #if os(macOS)
        self.preferredURL = preferredURL ?? Self.macOSUserHomeDirectory()
            .appendingPathComponent("mimiTrendsiOS.log")
        #else
        self.preferredURL = preferredURL ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("mimiTrendsiOS.log")
        #endif
    }

    func record(_ level: Level = .info, _ component: String, _ event: String, _ details: String = "") {
        let line = consoleLine(level, component, event, details)
        queue.async { [self] in append(line) }
    }

    private func consoleLine(_ level: Level, _ component: String, _ event: String, _ details: String) -> String {
        let line = "\(Self.timestamp()) \(level.rawValue) [\(component)] \(event)\(details.isEmpty ? "" : " \(details)")"
        switch level {
        case .info: console.info("\(line, privacy: .public)")
        case .warning: console.warning("\(line, privacy: .public)")
        case .error: console.error("\(line, privacy: .public)")
        }
        return line
    }

    func fileURL() -> URL? {
        queue.sync { activeURL ?? prepareFile() }
    }

    private func append(_ line: String) {
        guard let url = activeURL ?? prepareFile(), let bytes = (line + "\n").data(using: .utf8) else { return }
        do {
            if let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber,
               size.intValue + bytes.count > maximumBytes {
                let previous = url.deletingPathExtension().appendingPathExtension("previous.log")
                try? FileManager.default.removeItem(at: previous)
                try FileManager.default.moveItem(at: url, to: previous)
                try Self.createEmptyLog(at: url)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            }
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: bytes)
        } catch {
            console.error("File log write failed: \(String(describing: type(of: error)), privacy: .public)")
        }
    }

    private func prepareFile() -> URL? {
        #if os(macOS)
        let containerLog = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("mimiTrendsiOS.log")
        #endif
        let fallback = FileManager.default.temporaryDirectory.appendingPathComponent("mimiTrendsiOS.log")
        #if os(macOS)
        let candidates = [preferredURL, containerLog, fallback]
        #else
        let candidates = [preferredURL, fallback]
        #endif
        for candidate in candidates {
            do {
                if !FileManager.default.fileExists(atPath: candidate.path) {
                    try Self.createEmptyLog(at: candidate)
                }
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: candidate.path)
                activeURL = candidate
                if candidate != preferredURL {
                    console.warning("Preferred log unavailable; using \(candidate.path, privacy: .public)")
                }
                return candidate
            } catch { continue }
        }
        console.error("No writable diagnostics file in temporary storage")
        return nil
    }

    private static func timestamp() -> String {
        Date.ISO8601FormatStyle(includingFractionalSeconds: true).format(.now)
    }

    private static func createEmptyLog(at url: URL) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: Data(),
                                             attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    #if os(macOS)
    private static func macOSUserHomeDirectory() -> URL {
        guard let user = getpwuid(getuid()), let path = user.pointee.pw_dir else {
            return FileManager.default.homeDirectoryForCurrentUser
        }
        return URL(fileURLWithPath: String(cString: path), isDirectory: true)
    }
    #endif
}
