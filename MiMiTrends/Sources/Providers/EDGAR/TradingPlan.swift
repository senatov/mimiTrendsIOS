import Foundation

struct TradingPlan: Identifiable, Sendable {
    enum Direction: Int, Sendable {
        case purchase, sale, review, terminated

        var title: String {
            switch self {
            case .purchase: "Planned purchase"
            case .sale: "Planned sale"
            case .review: "Review disclosure"
            case .terminated: "Termination reported"
            }
        }
    }

    let symbol: String
    let person: String
    let role: String
    let adopted: String
    let expires: String
    let amount: String
    let direction: Direction
    let filed: String
    let source: URL
    let form: String
    let excerpt: String

    var announcedWindow = ""
    var earliest: String { announcedWindow.isEmpty ? Self.firstWindow(in: excerpt) : announcedWindow }

    static func firstWindow(in text: String) -> String {
        let pattern = /(?i)first trad(?:e|ing)(?: window)?[^.]{0,100}?((?:January|February|March|April|May|June|July|August|September|October|November|December) [0-9]{1,2}, [0-9]{4})/
        return text.firstMatch(of: pattern).map { String($0.1) } ?? ""
    }

    var id: String { "\(source.absoluteString)#\(person)-\(adopted)-\(direction.rawValue)-\(amount)" }

    static func classify(_ text: String) -> Direction {
        let lower = text.lowercased()
        if lower.contains("terminated") || lower.contains("cancelled") || lower.contains("canceled") {
            return .terminated
        }
        guard !["repurchase", "buyback", "purchase or sale", "buy or sell", "purchase or sell",
                "purchase and sale", "not to purchase", "does not", "no longer", "option to purchase", "options to purchase",
                "right to purchase", "may purchase", "not purchase", "to purchase or"].contains(where: lower.contains)
        else { return .review }
        let buy = lower.contains(/\b(to (purchase|buy)|purchase of|purchases of|to be purchased|acquire up to)\b/)
        let sell = lower.contains(/\b(to sell|sale of|sales of|to be sold|selling)\b/)
        if buy == sell { return .review }
        return buy ? .purchase : .sale
    }

    static func date(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for format in ["yyyy-MM-dd", "MMMM d, yyyy", "MMM d, yyyy", "M/d/yyyy"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }

    private var identity: String {
        [symbol, person, adopted].joined(separator: "|").lowercased()
    }

    static func current(_ plans: [Self], now: Date) -> [Self] {
        var seen = Set<String>()
        let closed = Set(plans.filter { $0.direction == .terminated && !$0.adopted.isEmpty }.map(\.identity))
        return plans.sorted { $0.filed > $1.filed }.filter { plan in
            guard plan.direction != .terminated, !closed.contains(plan.identity),
                  seen.insert(plan.id).inserted else { return false }
            if let end = date(plan.expires) { return end.addingTimeInterval(86400) > now }
            if let opening = date(plan.earliest), opening.addingTimeInterval(86400) > now { return true }
            return date(plan.filed).map { now.timeIntervalSince($0) < 30 * 86400 } ?? false
        }.sorted {
            if $0.direction != $1.direction { return $0.direction.rawValue < $1.direction.rawValue }
            return $0.filed > $1.filed
        }
    }
}

/// Read the individual Item 408 facts, keeping separate people in one table independent.
enum TradingPlanParser {
    static func parse(_ html: String, symbol: String, filed: String, form: String, source: URL) -> [TradingPlan] {
        guard html.contains("TrdArrIndName") else { return [] }
        let document = html as NSString
        guard let nameTag = try? NSRegularExpression(pattern: #"(?i)<ix:nonNumeric\b[^>]*\bname=["'][^"']*:TrdArrIndName["'][^>]*>"#) else { return [] }
        let names = nameTag.matches(in: html, range: NSRange(location: 0, length: document.length))
        var result = [TradingPlan]()
        for (index, match) in names.enumerated() {
            let start = match.range.location
            let limit = index + 1 < names.count ? names[index + 1].range.location : document.length
            let fragment = document.substring(with: NSRange(location: start, length: min(24_000, limit - start)))
            let firstClose = fragment.range(of: #"</(?:td|div)\s*>"#, options: [.regularExpression, .caseInsensitive])
            let table = firstClose.map { fragment[$0].lowercased().hasPrefix("</td") } ?? false
            let boundary = table ? #"</tr\s*>"# : #"</(?:p|div)\s*>"#
            let end = fragment.range(of: boundary, options: [.regularExpression, .caseInsensitive])
            let block = String(fragment[..<(end?.lowerBound ?? fragment.endIndex)])
            guard let person = fact("IndName", in: block), !person.isEmpty else { continue }
            let adopted = fact("AdoptionDate", in: block) ?? ""
            let expires = fact("ExpirationDate", in: block) ?? ""
            let terminated = fact("TerminationDate", in: block) != nil
            let amount = fact("SecuritiesAggAvailAmt", in: block) ?? ""
            let excerpt = String(plain(block).prefix(900))
            guard terminated || !adopted.isEmpty || !expires.isEmpty else { continue }
            result.append(TradingPlan(symbol: symbol, person: person, role: fact("IndTitle", in: block) ?? "",
                adopted: adopted, expires: expires, amount: amount,
                direction: terminated ? .terminated : TradingPlan.classify(excerpt),
                filed: filed, source: source, form: form, excerpt: excerpt))
        }
        return result
    }

    private static func fact(_ key: String, in block: String) -> String? {
        let pattern = #"(?is)<ix:(?:nonNumeric|nonFraction)\b[^>]*\bname=["'][^"']*:TrdArr"# + key
            + #"["'][^>]*>.*?</ix:(?:nonNumeric|nonFraction)>"#
        guard let range = block.range(of: pattern, options: .regularExpression) else { return nil }
        return plain(String(block[range]))
    }

    static func plain(_ html: String) -> String {
        html.replacingOccurrences(of: "<[^>]*>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"&(?:nbsp|#160|#xA0);"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"&(?:#8220|ldquo);"#, with: "“", options: .regularExpression)
            .replacingOccurrences(of: #"&(?:#8221|rdquo);"#, with: "”", options: .regularExpression)
            .replacingOccurrences(of: "&#8217;", with: "’")
            .replacingOccurrences(of: "&amp;", with: "&")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

extension TradingPlanParser {
    static func exhibit(in html: String, relativeTo source: URL) -> URL? {
        let link = /href\s*=\s*["']([a-z0-9_.-]+\.html?)["'][^>]*>(.{0,200}?)<\/a>/.ignoresCase()
        for match in html.matches(of: link) {
            let name = String(match.1)
            if name.lowercased().contains(/(?:ex|exhibit)[_.-]?99[_.-]?1\b/) || plain(String(match.2)).hasPrefix("99.1") {
                return source.deletingLastPathComponent().appendingPathComponent(name)
            }
        }
        return nil
    }

    static func announcements(_ html: String, symbol: String, filed: String, source: URL) -> [TradingPlan] {
        guard html.localizedCaseInsensitiveContains("purchase") else { return [] }
        let text = plain(html)
        let intent = /\b(?:plans?|intends?|agreed|committed|intends? to use (?:his|her) personal funds) to purchase\b/.ignoresCase()
        var results = [TradingPlan]()
        for match in text.matches(of: intent) {
            let before = text[..<match.range.lowerBound].suffix(900)
            let after = text[match.range.upperBound...].prefix(300)
            let sentence = String(before.components(separatedBy: ". ").last ?? "") + String(match.output)
                + String(after).components(separatedBy: ". ")[0]
            let context = (String(before) + sentence).lowercased()
            let subject = String(before.components(separatedBy: ". ").last ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard context.contains(/\b(ceo|cfo|chief executive officer|president|director|founder)\b/),
                  context.contains("10b5-1") || context.contains("personal funds"),
                  sentence.lowercased().contains(/\b(shares|stock|ads|adss)\b/),
                  !subject.lowercased().contains(/\b(company|issuer|board|corporation|subsidiary|fund|bank|inc|llc|ltd|corp)\b/),
                  !subject.isEmpty, subject.count < 150,
                  TradingPlan.classify(sentence) == .purchase else { continue }
            let window = TradingPlan.firstWindow(in: String(text[match.range.upperBound...].prefix(850)))
            results.append(TradingPlan(symbol: symbol, person: subject, role: "", adopted: "",
                                       expires: "", amount: "", direction: .purchase, filed: filed,
                                       source: source, form: "8-K", excerpt: sentence, announcedWindow: window))
        }
        return results
    }
}
