import Foundation

struct EDGARInsiderPurchase: Codable, Sendable, Equatable, Identifiable {
    let id: String
    let tradeDate: String
    let security: String
    let shares: Decimal
    let price: Decimal
    let notes: [String]

    var value: Decimal { shares * price }
}

struct EDGARInsiderFiling: Codable, Sendable, Equatable, Identifiable {
    let id: String
    let symbol: String
    let owners: [String]
    let acceptedAt: Date
    var firstSeenAt: Date
    let documentURL: URL
    let isAmendment: Bool
    let isTradingPlan: Bool
    let purchases: [EDGARInsiderPurchase]
    var openInsiderCompany: String?

    static func parse(
        _ data: Data, id: String, acceptedAt: Date, firstSeenAt: Date, documentURL: URL
    ) throws -> Self? {
        let delegate = EDGAROwnershipParser()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse(), delegate.isOwnershipDocument else { throw EDGARInsiderError.invalidDocument }
        guard !delegate.symbol.isEmpty, !delegate.trades.isEmpty else { return nil }
        return Self(
            id: id, symbol: delegate.symbol, owners: delegate.owners,
            acceptedAt: acceptedAt, firstSeenAt: firstSeenAt, documentURL: documentURL,
            isAmendment: delegate.isAmendment, isTradingPlan: delegate.isTradingPlan,
            purchases: delegate.trades.enumerated().map { index, trade in
                EDGARInsiderPurchase(
                    id: "\(id)-\(index)", tradeDate: trade.date, security: trade.security,
                    shares: trade.shares, price: trade.price,
                    notes: trade.noteIDs.compactMap { delegate.notes[$0] }
                )
            }
        )
    }

    static func normalizedSymbol(_ symbol: String) -> String {
        symbol.trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased().replacingOccurrences(of: ".", with: "-")
    }
}

enum EDGARInsiderError: Error {
    case invalidDocument
    case httpStatus(Int)
}

private final class EDGAROwnershipParser: NSObject, XMLParserDelegate {
    struct Trade {
        let date: String
        let security: String
        let shares: Decimal
        let price: Decimal
        let noteIDs: [String]
    }

    private struct Element {
        let name: String
        let attributes: [String: String]
        var text = ""
    }

    private var stack: [Element] = []
    private var transaction: [String: String] = [:]
    private var noteIDs: [String] = []
    private var owner: [String: String] = [:]
    private(set) var notes: [String: String] = [:]
    private(set) var symbol = ""
    private(set) var owners: [String] = []
    private(set) var trades: [Trade] = []
    private(set) var isOwnershipDocument = false
    private(set) var isTradingPlan = false
    private(set) var isAmendment = false

    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
        qualifiedName: String?, attributes: [String: String]
    ) {
        if stack.isEmpty { isOwnershipDocument = name == "ownershipDocument" }
        if name == "nonDerivativeTransaction" { transaction = [:]; noteIDs = [] }
        if name == "reportingOwner" { owner = [:] }
        if name == "footnoteId", stack.contains(where: { $0.name == "nonDerivativeTransaction" }),
           let id = attributes["id"], !noteIDs.contains(id) { noteIDs.append(id) }
        stack.append(Element(name: name, attributes: attributes))
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if !stack.isEmpty { stack[stack.count - 1].text += string }
    }

    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        if let text = String(data: data, encoding: .utf8) { self.parser(parser, foundCharacters: text) }
    }

    func parser(
        _ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?
    ) {
        guard let element = stack.popLast() else { return }
        let text = element.text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "issuerTradingSymbol": symbol = EDGARInsiderFiling.normalizedSymbol(text)
        case "documentType": isAmendment = text == "4/A"
        case "aff10b5One": isTradingPlan = Self.flag(text)
        case "footnote":
            if let id = element.attributes["id"], !text.isEmpty { notes[id] = text }
        case "reportingOwner": appendOwner()
        case "nonDerivativeTransaction": appendPurchase()
        default:
            if stack.contains(where: { $0.name == "reportingOwner" }), !text.isEmpty {
                owner[name] = text
            }
            if stack.contains(where: { $0.name == "nonDerivativeTransaction" }), !text.isEmpty {
                transaction[name == "value" ? (stack.last?.name ?? name) : name] = text
            }
        }
        if !stack.isEmpty { stack[stack.count - 1].text += element.text }
    }

    private func appendOwner() {
        guard let name = owner["rptOwnerName"] else { return }
        var roles: [String] = []
        if Self.flag(owner["isOfficer"]) { roles.append(owner["officerTitle"] ?? "Officer") }
        if Self.flag(owner["isDirector"]) { roles.append("Director") }
        if Self.flag(owner["isTenPercentOwner"]) { roles.append("10% owner") }
        if Self.flag(owner["isOther"]) { roles.append(owner["otherText"] ?? "Other") }
        owners.append(roles.isEmpty ? name : "\(name), \(roles.joined(separator: " / "))")
    }

    private func appendPurchase() {
        func decimal(_ text: String?) -> Decimal? {
            guard let text, text.wholeMatch(of: /[+]?(?:[0-9]+(?:[.][0-9]*)?|[.][0-9]+)/) != nil else { return nil }
            return Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))
        }
        guard transaction["transactionCode"] == "P", transaction["transactionAcquiredDisposedCode"] == "A",
              let date = transaction["transactionDate"], !date.isEmpty,
              let shares = decimal(transaction["transactionShares"]),
              let price = decimal(transaction["transactionPricePerShare"]),
              shares > 0, price > 0 else { return }
        trades.append(Trade(date: date, security: transaction["securityTitle"] ?? "", shares: shares,
                            price: price, noteIDs: noteIDs))
    }

    private static func flag(_ text: String?) -> Bool {
        text == "1" || text?.lowercased() == "true"
    }
}
