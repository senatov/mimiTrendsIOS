import Foundation

actor EDGARInsiderService {
    static let shared = EDGARInsiderService()
    static let visibilityInterval: TimeInterval = 7 * 86_400
    private static let firstSeenKey = "radar.edgar.firstSeen.v1"
    private static let refreshInterval: TimeInterval = 300

    private struct Company: Decodable {
        let cik_str: Int
        let ticker: String
    }

    private struct Submissions: Decodable {
        struct Filings: Decodable {
            struct Recent: Decodable {
                let form: [String]
                let accessionNumber: [String]
                let acceptanceDateTime: [String]
                let primaryDocument: [String]
            }
            let recent: Recent
        }
        let filings: Filings
    }

    private let load: @Sendable (URLRequest) async throws -> (Data, URLResponse)
    private let persistFirstSeen: Bool
    private var firstSeen: [String: TimeInterval]
    private var issuers: [String: Int] = [:]
    private var issuersExpireAt = Date.distantPast
    private var filingCache: [String: (filing: EDGARInsiderFiling?, expires: Date)] = [:]
    private var symbols: [String: (filings: [EDGARInsiderFiling], refreshAt: Date)] = [:]
    private var nextRequest = ContinuousClock.now
    private var cooldownUntil = ContinuousClock.now

    init(
        persistFirstSeen: Bool = true,
        load: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse) = {
            try await URLSession.shared.data(for: $0)
        }
    ) {
        self.load = load
        self.persistFirstSeen = persistFirstSeen
        firstSeen = persistFirstSeen
            ? UserDefaults.standard.dictionary(forKey: Self.firstSeenKey) as? [String: TimeInterval] ?? [:]
            : [:]
    }

    func purchases(for requestedSymbol: String, now referenceTime: Date? = nil) async throws -> [EDGARInsiderFiling] {
        let now = referenceTime ?? .now
        let symbol = EDGARInsiderFiling.normalizedSymbol(requestedSymbol)
        let cutoff = now.addingTimeInterval(-Self.visibilityInterval)
        if let cache = symbols[symbol], cache.refreshAt > now {
            return cache.filings.filter { $0.acceptedAt >= cutoff && $0.acceptedAt <= now }
        }
        if issuersExpireAt <= now {
            let data = try await request(URL(string: "https://www.sec.gov/files/company_tickers.json")!)
            let companies = try JSONDecoder().decode([String: Company].self, from: data)
            issuers = Dictionary(companies.values.map { (EDGARInsiderFiling.normalizedSymbol($0.ticker), $0.cik_str) },
                                 uniquingKeysWith: { first, _ in first })
            issuersExpireAt = now.addingTimeInterval(86_400)
        }
        guard let cik = issuers[symbol] else { return [] }
        let submissionsURL = URL(string: "https://data.sec.gov/submissions/CIK\(String(format: "%010lld", Int64(cik))).json")!
        let data = try await request(submissionsURL)
        let observedAt = referenceTime ?? .now
        let recent = try JSONDecoder().decode(Submissions.self, from: data).filings.recent
        var results: [EDGARInsiderFiling] = []
        let dates = ISO8601DateFormatter()
        dates.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let fallbackDates = ISO8601DateFormatter()
        let count = min(recent.form.count, recent.accessionNumber.count,
                        recent.acceptanceDateTime.count, recent.primaryDocument.count)
        filingCache = filingCache.filter { $0.value.expires >= now }
        symbols = symbols.filter { $0.value.refreshAt >= cutoff }
        for index in 0..<count where recent.form[index] == "4" || recent.form[index] == "4/A" {
            let timestamp = recent.acceptanceDateTime[index]
            guard let acceptedAt = dates.date(from: timestamp) ?? fallbackDates.date(from: timestamp),
                  acceptedAt >= cutoff, acceptedAt <= now else { continue }
            let accession = recent.accessionNumber[index]
            let key = "\(cik)/\(accession)"
            if let cached = filingCache[key] {
                if let filing = cached.filing, filing.symbol == symbol { results.append(filing) }
                continue
            }
            guard let urls = Self.filingURLs(cik: cik, accession: accession, primaryDocument: recent.primaryDocument[index])
            else { continue }
            let xml: Data
            do {
                xml = try await request(urls.xml)
            } catch EDGARInsiderError.httpStatus(404) {
                continue
            }
            let seen = firstSeen[accession].map(Date.init(timeIntervalSince1970:)) ?? observedAt
            let filing: EDGARInsiderFiling?
            do {
                filing = try EDGARInsiderFiling.parse(xml, id: accession, acceptedAt: acceptedAt,
                                                      firstSeenAt: seen, documentURL: urls.index)
            } catch EDGARInsiderError.invalidDocument {
                AppDiagnostics.shared.record(.warning, "EDGAR", "invalid-document", "accession=\(accession)")
                continue
            }
            if let filing {
                firstSeen[accession] = seen.timeIntervalSince1970
                saveFirstSeen(now: now)
                if filing.symbol == symbol { results.append(filing) }
            }
            filingCache[key] = (filing, acceptedAt.addingTimeInterval(Self.visibilityInterval))
        }
        results.sort { $0.acceptedAt > $1.acceptedAt }
        symbols[symbol] = (results, now.addingTimeInterval(Self.refreshInterval))
        return results
    }

    static func filingIndex(cik: Int, accession: String) -> URL? {
        guard cik > 0, accession.wholeMatch(of: /[0-9]{10}-[0-9]{2}-[0-9]{6}/) != nil else { return nil }
        let folder = accession.replacingOccurrences(of: "-", with: "")
        return URL(string: "https://www.sec.gov/Archives/edgar/data/\(cik)/\(folder)/\(accession)-index.htm")
    }

    static func filingURLs(cik: Int, accession: String, primaryDocument: String) -> (xml: URL, index: URL)? {
        guard let index = filingIndex(cik: cik, accession: accession),
              let name = primaryDocument.split(separator: "/").last,
              name.range(of: "^[a-zA-Z0-9_.-]+\\.[xX][mM][lL]$", options: .regularExpression) != nil else { return nil }
        return (index.deletingLastPathComponent().appending(path: String(name)), index)
    }

    private func request(_ url: URL) async throws -> Data {
        guard ContinuousClock.now >= cooldownUntil else { throw EDGARInsiderError.httpStatus(429) }
        let start = max(ContinuousClock.now, nextRequest)
        nextRequest = start + .milliseconds(300)
        try await ContinuousClock().sleep(until: start)
        guard ContinuousClock.now >= cooldownUntil else { throw EDGARInsiderError.httpStatus(429) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("MiMiTrends public filing reader (https://miminavi.tech)",
                         forHTTPHeaderField: "User-Agent")
        let (data, response) = try await load(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            if status == 429 || status == 403 { cooldownUntil = .now + .seconds(300) }
            throw EDGARInsiderError.httpStatus(status)
        }
        return data
    }

    func openInsiderPurchases() async throws -> [EDGARInsiderFiling] {
        let filings = try await OpenInsider.fetch()
        var results: [EDGARInsiderFiling] = []
        for var filing in filings {
            if let seen = firstSeen[filing.id] {
                filing.firstSeenAt = Date(timeIntervalSince1970: seen)
            } else {
                firstSeen[filing.id] = filing.firstSeenAt.timeIntervalSince1970
            }
            results.append(filing)
        }
        if !results.isEmpty { saveFirstSeen(now: .now) }
        return results
    }

    private func saveFirstSeen(now: Date) {
        guard persistFirstSeen else { return }
        let cutoff = now.addingTimeInterval(-Self.visibilityInterval * 2).timeIntervalSince1970
        firstSeen = firstSeen.filter { $0.value >= cutoff }
        UserDefaults.standard.set(firstSeen, forKey: Self.firstSeenKey)
    }
}
