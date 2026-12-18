import Foundation

enum OpenInsider {
    // Use three filing days to cover midnight. Filter to a rolling six hours below.
    static let url = URL(string: "http://openinsider.com/screener?fd=3&td=0&xp=1&vl=25&sic1=-1&sicl=100&sich=9999&isceo=1&iscfo=1&grp=0&sortcol=0&cnt=100&page=1")!

    nonisolated static func fetch() async throws -> [EDGARInsiderFiling] {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: URLRequest(url: url, timeoutInterval: 15))
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.host == url.host,
              data.count < 2_000_000 else { throw URLError(.badServerResponse) }
        let html = String(decoding: data, as: UTF8.self)
        guard html.contains("id=\"results\"") else { throw URLError(.cannotParseResponse) }
        return parse(html, now: .now)
    }

    static func parse(_ html: String, now: Date) -> [EDGARInsiderFiling] {
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.timeZone = TimeZone(identifier: "America/New_York")
        clock.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var latest: [String: EDGARInsiderFiling] = [:]
        for row in html.components(separatedBy: "</tr>") where row.contains("/Archives/edgar/data/") {
            let cells = row.components(separatedBy: "</td>")
            guard cells.count >= 14, text(cells[7]) == "P - Purchase",
                  let accepted = clock.date(from: text(cells[1])),
                  (0...21600).contains(now.timeIntervalSince(accepted)),
                  let path = cells[1].firstMatch(of: #/www\.sec\.gov/Archives/edgar/data/([0-9]+)/([0-9]{10})([0-9]{2})([0-9]{6})/#),
                  let cik = Int(path.1),
                  let ticker = cells[3].firstMatch(of: #/href="/([A-Za-z0-9.-]{1,10})"/#),
                  let price = number(cells[8]), price > 0,
                  let shares = number(cells[9]), shares > 0,
                  let value = number(cells[12]), value >= 25000 else { continue }
            let symbol = EDGARInsiderFiling.normalizedSymbol(String(ticker.1))
            guard MarketCandidateFilter.supportsUSSymbol(symbol),
                  latest[symbol].map({ $0.acceptedAt < accepted }) ?? true else { continue }
            let id = "\(path.2)-\(path.3)-\(path.4)"
            // Never follow a URL supplied by the HTTP feed.
            guard let index = EDGARInsiderService.filingIndex(cik: cik, accession: id) else { continue }
            let trade = EDGARInsiderPurchase(id: id, tradeDate: text(cells[2]), security: "",
                shares: shares, price: price, notes: ["OpenInsider summary. Verify amounts in the original SEC filing."])
            latest[symbol] = EDGARInsiderFiling(id: id, symbol: symbol,
                owners: [text(cells[5]) + " · " + text(cells[6])], acceptedAt: accepted, firstSeenAt: now,
                documentURL: index, isAmendment: cells[1].contains("4/A"), isTradingPlan: false,
                purchases: [trade], openInsiderCompany: text(cells[4]))
        }
        return latest.values.sorted { $0.acceptedAt > $1.acceptedAt }
    }

    private static func text(_ cell: String) -> String {
        String(cell.suffix(4096)).replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&#39;", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func number(_ cell: String) -> Decimal? {
        let digits = text(cell).filter { !"$,+".contains($0) }
        guard digits.wholeMatch(of: /[0-9]+(?:\.[0-9]+)?/) != nil else { return nil }
        return Decimal(string: digits, locale: Locale(identifier: "en_US_POSIX"))
    }
}

extension EDGARInsiderFiling {
    // Primary filings win ties. Ignore arrival order and compare publication times.
    static func newest(_ filings: [Self]) -> Self? {
        filings.max { lhs, rhs in
            if lhs.acceptedAt != rhs.acceptedAt { return lhs.acceptedAt < rhs.acceptedAt }
            if (lhs.openInsiderCompany == nil) != (rhs.openInsiderCompany == nil) {
                return lhs.openInsiderCompany != nil
            }
            return lhs.id < rhs.id
        }
    }

    var disclosureRow: ScanResult {
        let epoch = Int64(acceptedAt.timeIntervalSince1970 * 1000)
        let price = NSDecimalNumber(decimal: purchases.first?.price ?? 0).doubleValue
        return ScanResult(symbol: symbol, price: price, priceCurrency: "USD", anomalyScore: 0,
            priceAnomaly: nil, volumeAnomaly: nil, rangeAnomaly: nil, relativeVolume: nil,
            candleBodyRatio: 0, windowChangePercent: 0, windowVolume: 0, sessionVolume: 0,
            sessionTurnover: 0, signalAgeMinutes: 0, signalSource: "Insider purchase",
            updatedAtMillis: epoch, dataStatus: "FORM_4", signalWindowLabel: "—", signalEpochMillis: epoch)
    }
}

extension ScanResult {
    var isDisclosure: Bool { dataStatus == "FORM_4" }
}
