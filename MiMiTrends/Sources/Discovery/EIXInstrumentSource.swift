import Foundation
import zlib

/// Uses the public opening pre-trade file as a conservative daily set of EIX ISINs.
struct EIXInstrumentSource: Sendable {
    private struct FileEntry: Decodable { let fileName: String }
    static let minimumDistinctISINs = 1_000
    private let session: URLSession

    init(session: URLSession = .shared) { self.session = session }

    /// Returns true when the cached ISIN set should be refreshed from the EIX pretrade file.
    /// New files are published on trading days (weekdays); on weekends we only refresh if the
    /// cache is missing or too small. The caller controls the minimum interval between attempts.
    static func shouldRefresh(at date: Date, cachedCount: Int) -> Bool {
        cachedCount < minimumDistinctISINs || !RadarTradingMarket.germany.calendar.isDateInWeekend(date)
    }

    func load() async throws -> Set<String> {
        let root = URL(string: "https://european-investor-exchange.com")!
        let index = root.appending(path: "/api/trade-files")
        var indexParts = URLComponents(url: index, resolvingAgainstBaseURL: false)!
        indexParts.queryItems = [URLQueryItem(name: "tradeFileType", value: "pretrade")]
        let entries = try JSONDecoder().decode([FileEntry].self, from: try await data(indexParts.url!))
        guard let key = Self.openingFile(in: entries.map(\.fileName)) else {
            throw EIXSourceError.missingFile
        }
        var fileParts = URLComponents(url: root.appending(path: "/api/trade-file-contents"),
                                      resolvingAgainstBaseURL: false)!
        fileParts.queryItems = [URLQueryItem(name: "key", value: key),
                                URLQueryItem(name: "attachmentFilename", value: "Pretrade.csv.gz")]
        let request = URLRequest(url: fileParts.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        let (file, response) = try await session.download(for: BrowserPageRequest.configured(request))
        defer { try? FileManager.default.removeItem(at: file) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw EIXSourceError.invalidResponse }
        let isins = try Self.validate(Self.parseGzip(file))
        AppDiagnostics.shared.record(.info, "EIX", "snapshot-loaded",
                                     "isins=\(isins.count) footprintMiB=\(AppDiagnostics.footprintMiB())")
        return isins
    }

    static func validate(_ isins: Set<String>) throws -> Set<String> {
        guard isins.count >= minimumDistinctISINs else {
            throw EIXSourceError.incompleteFile(count: isins.count)
        }
        return isins
    }

    private func data(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await BrowserPageRequest.send(request, using: session)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200 else {
            throw EIXSourceError.invalidResponse
        }
        return data
    }

    static func openingFile(in keys: [String]) -> String? {
        let valid = keys.compactMap { key -> (day: String, timestamp: Int64, key: String)? in
            let parts = key.split(separator: "/")
            guard parts.count == 3, parts[0] == "pretrade", parts[1].count == 10,
                  parts[2].hasPrefix("Pretrade."), parts[2].hasSuffix(".csv.gz"),
                  let timestamp = Int64(parts[2].dropFirst(9).dropLast(7)) else { return nil }
            return (String(parts[1]), timestamp, key)
        }
        guard let newestDay = valid.map(\.day).max() else { return nil }
        return valid.filter { $0.day == newestDay }.min { $0.timestamp < $1.timestamp }?.key
    }

    static func parseGzip(_ file: URL) throws -> Set<String> {
        guard let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              (2...15_000_000).contains(size), let stream = gzopen(file.path, "rb") else {
            throw EIXSourceError.invalidResponse
        }
        defer { gzclose(stream) }
        // zlib can silently pass uncompressed input through.
        guard gzdirect(stream) == 0 else { throw EIXSourceError.invalidResponse }
        var scanner = ISINScanner()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        var total = 0
        while true {
            try Task.checkCancellation()
            let count = buffer.withUnsafeMutableBytes { gzread(stream, $0.baseAddress, UInt32($0.count)) }
            guard count > 0 else {
                var status: Int32 = 0
                _ = gzerror(stream, &status)
                guard count == 0, status == Z_OK, gzeof(stream) != 0 else { throw EIXSourceError.invalidResponse }
                return scanner.isins
            }
            total += Int(count)
            guard total <= 80_000_000 else { throw EIXSourceError.invalidResponse }
            scanner.consume(buffer.prefix(Int(count)))
        }
    }

    static func parseISINs(_ csv: Data) -> Set<String> {
        var scanner = ISINScanner()
        scanner.consume(csv)
        return scanner.isins
    }

    // Only the second CSV field survives a buffer boundary, even for malformed rows.
    private struct ISINScanner {
        var isins = Set<String>()
        var field = 0
        var code = [UInt8]()

        mutating func consume(_ bytes: some Sequence<UInt8>) {
            for byte in bytes {
                switch byte {
                case 10:
                    field = 0
                    code.removeAll(keepingCapacity: true)
                case 44 where field == 0:
                    field = 1
                case 44 where field == 1:
                    if code.count == 12 { isins.insert(String(decoding: code, as: UTF8.self)) }
                    field = 2
                default:
                    guard field == 1 else { continue }
                    let letter = (65...90).contains(byte) && code.count < 11
                    let digit = (48...57).contains(byte) && code.count >= 2 && code.count < 12
                    if letter || digit { code.append(byte) } else { field = 2 }
                }
            }
        }
    }
}

enum EIXSourceError: Error { case missingFile, incompleteFile(count: Int), invalidResponse }

/// Matches insider tickers to the full listing directory, independently of the Radar scan pool.
/// Unknown mappings stay hidden: an unverified ticker must not look like an actionable Radar row.
enum RadarInsiderEIXFilter {
    static func normalized(_ symbol: String) -> String {
        symbol.trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased().replacing(".", with: "-")
    }

    static func supportedSymbols(symbolISINs: [String: String], availableISINs: Set<String>) -> Set<String> {
        let available = Set(availableISINs.map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        })
        return Set(symbolISINs.compactMap { symbol, isin in
            available.contains(isin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())
                ? normalized(symbol) : nil
        })
    }

    static func isSupported(_ symbol: String, supported: Set<String>) -> Bool {
        supported.contains(normalized(symbol))
    }
}
