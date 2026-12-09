#if os(macOS) && (DEBUG || DEVELOPER_ID_DMG)
import Foundation

enum ScalableCLI {
    #if DEVELOPER_ID_DMG
    static let enabledKey = "scalable.cli.dmg.enabled.v1"
    #else
    static let enabledKey = "scalable.cli.enabled.v1"
    #endif
    private static let executablePaths = ["/opt/homebrew/bin/sc", "/usr/local/bin/sc"]

    static func verifySession() async throws {
        let data = try await run(["whoami", "--json"])
        guard try JSONDecoder().decode(ResponseStatus.self, from: data).ok else {
            throw Failure.request
        }
    }

    static func quote(isin: String) async throws -> Quote {
        let data = try await run(["broker", "quote", "--isin", isin, "--json"])
        let response = try JSONDecoder().decode(QuoteResponse.self, from: data)
        let quote = response.data.result
        guard response.ok, quote.isin == isin, quote.midPrice > 0, quote.midPrice.isFinite else {
            throw Failure.request
        }
        return quote
    }

    private static func run(_ arguments: [String]) async throws -> Data {
        try await Task.detached(priority: .utility) {
            guard let executablePath = executablePaths.first(where: {
                FileManager.default.isExecutableFile(atPath: $0)
            }) else { throw Failure.missingCLI }

            let process = Process()
            let output = Pipe()
            process.executableURL = URL(fileURLWithPath: executablePath)
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            let timeout = DispatchWorkItem {
                if process.isRunning { process.terminate() }
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 15, execute: timeout)
            defer { timeout.cancel() }
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw Failure.request }
            return data
        }.value
    }

    struct Quote: Decodable, Sendable {
        let isin: String
        let midPrice: Double
        let currency: String
        let outdated: Bool
        let timestamp: String
        let venue: String

        enum CodingKeys: String, CodingKey {
            case isin
            case midPrice = "quote_mid_price"
            case currency = "quote_currency"
            case outdated = "quote_is_outdated"
            case timestamp = "quote_timestamp_utc"
            case venue = "quote_venue"
        }

        var quotedAt: Date? {
            try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(timestamp)
        }
    }

    private struct ResponseStatus: Decodable {
        let ok: Bool
    }

    private struct QuoteResponse: Decodable {
        struct Payload: Decodable {
            let result: Quote
        }

        let ok: Bool
        let data: Payload
    }

    enum Failure: LocalizedError {
        case missingCLI
        case request

        var errorDescription: String? {
            switch self {
            case .missingCLI: "Scalable CLI was not found in the Homebrew bin directories."
            case .request: "Scalable CLI could not complete the request."
            }
        }
    }
}
#endif
