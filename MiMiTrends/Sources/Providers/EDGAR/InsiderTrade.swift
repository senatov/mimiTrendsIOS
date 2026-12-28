import Foundation

enum InsiderSide: String, Codable, CaseIterable {
    case buy, sell
    var url: URL { URL(string: "https://insiderhawk.com/?tab=\(rawValue)s")! }
}

struct InsiderTrade: Codable, Identifiable, Equatable {
    let id: String
    let symbol: String
    let company: String
    let owner: String
    let role: String?
    let side: InsiderSide
    let filed: Date
    let traded: String
    let shares: Decimal
    let price: Decimal
    let value: Decimal
    let plan: Bool
    var firstSeen: Date
    var cik: Int?

    var documentURL: URL {
        let accession = String(id.prefix(20))
        if let cik {
            let folder = accession.replacingOccurrences(of: "-", with: "")
            return URL(string: "https://www.sec.gov/Archives/edgar/data/\(cik)/\(folder)/\(accession)-index.html")!
        }
        return URL(string: "https://www.sec.gov/edgar/search/#/q=\(accession)&forms=4")!
    }

    private struct Row: Decodable {
        let ticker, company_name, insider_name, transaction_date, filed_at, row_key: String
        let insider_role: String?
        let transaction_type: InsiderSide
        let shares, price_per_share, value: Decimal
        let is_10b5_1: Bool?
    }

    // Decode the embedded data only. Never execute page scripts.
    static func parse(_ html: String, side: InsiderSide, now: Date) throws -> [Self] {
        let decoder = JSONDecoder()
        decoder.allowsJSON5 = true
        let matches = html.matches(of: #/\{ticker:"(?:[^"\\]|\\.)*+",company_name:.*?,key:"[^"]+"\}/#)
        guard !matches.isEmpty, matches.count == html.components(separatedBy: "filed_at:").count - 1
        else { throw URLError(.cannotParseResponse) }
        return try matches.map { match in
            let json = String(match.0).replacing(":!0,", with: ":true,").replacing(":!1,", with: ":false,")
            return try trade(decoder.decode(Row.self, from: Data(json.utf8)), side: side, now: now)
        }
    }

    static func parsePage(_ data: Data, side: InsiderSide, now: Date) throws -> [Self] {
        try JSONDecoder().decode([Row].self, from: data).map { try trade($0, side: side, now: now) }
    }

    private static func trade(_ row: Row, side: InsiderSide, now: Date) throws -> Self {
        guard row.transaction_type == side,
              row.row_key.wholeMatch(of: /[0-9]{10}-[0-9]{2}-[0-9]{6}\|[PS]/) != nil,
              row.row_key.hasSuffix(side == .buy ? "|P" : "|S"),
              let filed = try? Date(row.filed_at, strategy: .iso8601),
              !row.ticker.isEmpty, row.shares > 0, row.price_per_share >= 0
        else { throw URLError(.cannotParseResponse) }
        return Self(id: row.row_key, symbol: row.ticker.uppercased().replacing(".", with: "-"),
                    company: row.company_name, owner: row.insider_name, role: row.insider_role,
                    side: side, filed: filed, traded: String(row.transaction_date.prefix(10)),
                    shares: row.shares, price: row.price_per_share, value: row.value,
                    plan: row.is_10b5_1 == true, firstSeen: now)
    }
    var disclosureRow: ScanResult {
        let epoch = Int64(filed.timeIntervalSince1970 * 1000)
        let price = NSDecimalNumber(decimal: self.price).doubleValue
        return ScanResult(symbol: symbol, price: price, priceCurrency: "USD", anomalyScore: 0,
            priceAnomaly: nil, volumeAnomaly: nil, rangeAnomaly: nil, relativeVolume: nil,
            candleBodyRatio: 0, windowChangePercent: 0, windowVolume: 0, sessionVolume: 0,
            sessionTurnover: 0, signalAgeMinutes: 0, signalSource: "Insider trade",
            updatedAtMillis: epoch, dataStatus: "FORM_4", signalWindowLabel: "—", signalEpochMillis: epoch)
    }
}

extension ScanResult {
    var isDisclosure: Bool { dataStatus == "FORM_4" }
}
