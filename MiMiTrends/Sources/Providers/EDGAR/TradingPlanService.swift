import Foundation

actor TradingPlanService {
    static let shared = TradingPlanService()

    struct Report: Sendable {
        var plans = [TradingPlan]()
        var checked = 0
        var missing = [String]()
        var failures = 0
        var paused = false
    }

    private struct Company: Decodable {
        let cik_str: Int
        let ticker: String
    }

    private struct Submissions: Decodable {
        struct Filings: Decodable {
            struct Recent: Decodable {
                let form: [String]
                let accessionNumber: [String]
                let filingDate: [String]
                let primaryDocument: [String]
                let items: [String]
            }
            let recent: Recent
        }
        let filings: Filings
    }

    private var issuers = [String: Int]()
    private var expires = Date.distantPast
    private var nextRequest = ContinuousClock.now
    private var cooldown = ContinuousClock.now
    private var cache = [URL: [TradingPlan]]()
    private let load: @Sendable (URLRequest) async throws -> (Data, URLResponse)

    init(load: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse) = {
        try await URLSession.shared.data(for: $0)
    }) {
        self.load = load
    }

    func symbols(selected: String) async throws -> [String] {
        let store = try WatchlistStore(url: WatchlistStore.defaultURL())
        let symbols = try await store.load().map(\.symbol)
        var seen = Set<String>()
        return ([selected] + symbols).map { $0.uppercased() }.filter {
            MarketCandidateFilter.supportsUSSymbol($0) && seen.insert($0).inserted
        }
    }

    func issuerIDs(now: Date) async throws -> [String: Int] {
        if expires <= now {
            let data = try await request(URL(string: "https://www.sec.gov/files/company_tickers.json")!)
            let companies = try JSONDecoder().decode([String: Company].self, from: data)
            issuers = Dictionary(companies.values.map { ($0.ticker, $0.cik_str) }, uniquingKeysWith: { first, _ in first })
            expires = now.addingTimeInterval(86_400)
        }
        return issuers
    }

    func scan(_ symbols: [String], now: Date = .now) async throws -> Report {
        var report = Report()
        guard !symbols.isEmpty else { return report }
        let issuers = try await issuerIDs(now: now)
        for symbol in symbols {
            try Task.checkCancellation()
            guard let cik = issuers[symbol] else { report.missing.append(symbol); continue }
            do {
                let id = String(format: "%010lld", Int64(cik))
                let url = URL(string: "https://data.sec.gov/submissions/CIK\(id).json")!
                let data = try await request(url)
                let recent = try JSONDecoder().decode(Submissions.self, from: data).filings.recent
                try await inspect(recent, symbol: symbol, cik: cik, now: now, report: &report)
            } catch {
                try Task.checkCancellation()
                report.failures += 1
                if cooldown > .now { report.paused = true; break }
            }
        }
        report.plans = TradingPlan.current(report.plans, now: now)
        return report
    }

    private func inspect(_ recent: Submissions.Filings.Recent, symbol: String, cik: Int,
                         now: Date, report: inout Report) async throws {
        let count = min(recent.form.count, recent.accessionNumber.count, recent.filingDate.count,
                        recent.primaryDocument.count, recent.items.count)
        var reports = 0
        var releases = 0
        for i in 0..<count {
            let form = recent.form[i]
            let quarterly = ["10-Q", "10-K", "10-Q/A", "10-K/A"].contains(form)
            let release = form == "8-K" && (recent.items[i].contains("8.01") || recent.items[i].contains("7.01"))
            guard (quarterly && reports < 3) || (release && releases < 2),
                  let date = TradingPlan.date(recent.filingDate[i]), date <= now,
                  now.timeIntervalSince(date) < (quarterly ? 205 : 120) * 86_400 else { continue }
            let folder = recent.accessionNumber[i].replacingOccurrences(of: "-", with: "")
            let name = recent.primaryDocument[i]
            guard folder.wholeMatch(of: /[0-9]{18}/) != nil,
                  name.wholeMatch(of: /[A-Za-z0-9_.-]+\.html?/) != nil else { continue }
            if quarterly { reports += 1 } else { releases += 1 }
            let url = URL(string: "https://www.sec.gov/Archives/edgar/data/\(cik)/\(folder)/\(name)")!
            do {
                try Task.checkCancellation()
                if let saved = cache[url], saved.first?.symbol == symbol || saved.isEmpty {
                    report.plans += saved
                } else {
                    let html = try await document(url)
                    let plans: [TradingPlan]
                    if quarterly {
                        plans = TradingPlanParser.parse(html, symbol: symbol, filed: recent.filingDate[i],
                                                        form: form, source: url)
                    } else {
                        var announcements = TradingPlanParser.announcements(html, symbol: symbol,
                                                                          filed: recent.filingDate[i], source: url)
                        if announcements.isEmpty, let exhibit = TradingPlanParser.exhibit(in: html, relativeTo: url) {
                            let text = try await document(exhibit)
                            announcements += TradingPlanParser.announcements(text, symbol: symbol,
                                                                             filed: recent.filingDate[i], source: exhibit)
                        }
                        plans = announcements
                    }
                    if cache.count >= 200 { cache.removeAll(keepingCapacity: true) }
                    cache[url] = plans
                    report.plans += plans
                }
                report.checked += 1
            } catch {
                try Task.checkCancellation()
                if cooldown > .now { throw error }
                report.failures += 1
            }
        }
    }

    private func document(_ url: URL) async throws -> String {
        let data = try await request(url)
        guard let html = String(data: data, encoding: .utf8),
              html.localizedCaseInsensitiveContains("<html"),
              !html.contains("Undeclared Automated Tool") else { throw URLError(.cannotDecodeContentData) }
        return html
    }

    private enum AccessError: LocalizedError {
        case paused
        var errorDescription: String? { "SEC access paused. Retry in five minutes." }
    }

    private func request(_ url: URL) async throws -> Data {
        guard cooldown <= .now else { throw AccessError.paused }
        let start = max(nextRequest, .now)
        nextRequest = start + .milliseconds(400)
        try await ContinuousClock().sleep(until: start)
        guard cooldown <= .now else { throw AccessError.paused }
        var request = URLRequest(url: url, timeoutInterval: 25)
        request.setValue("MiMiTrends public filing reader (https://miminavi.tech)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await load(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            if status == 403 || status == 429 { cooldown = .now + .seconds(300) }
            AppDiagnostics.shared.record(.warning, "Events", "SEC-request-failed", "status=\(status)")
            if cooldown > .now { throw AccessError.paused }
            throw URLError(.badServerResponse)
        }
        return data
    }
}
