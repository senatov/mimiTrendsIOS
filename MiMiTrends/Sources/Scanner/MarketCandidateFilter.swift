import Foundation

enum MarketCandidateFilter {
    private static let usExchanges: Set<String> = [
        "NASDAQ", "NMS", "NGM", "NCM", "NYSE", "NYQ", "AMEX", "ASE", "NYSE AMERICAN"
    ]
    private static let germanExchanges: Set<String> = ["XETRA", "XETR", "FRANKFURT", "FRA", "GER"]

    /// Yahoo Finance suffix → expected trading currency.
    /// Focused on US and European listings; other global exchanges are excluded
    /// to keep the candidate pool aligned with EIX-eligible instruments.
    private static let suffixCurrency: [String: String] = [
        "DE": "EUR", "F": "EUR", "PA": "EUR", "AS": "EUR", "MI": "EUR",
        "HE": "EUR", "BR": "EUR", "BE": "EUR", "DU": "EUR", "HM": "EUR",
        "MU": "EUR", "SG": "EUR", "HA": "EUR", "X": "EUR", "VI": "EUR",
        "AT": "EUR", "LS": "EUR", "SW": "CHF",
    ]

    private static let excludedName = try! NSRegularExpression(
        pattern: #"\b(ETF|ETN|FUND|WARRANT|RIGHTS?|UNITS?|PREFERRED|PREFERENCE|LEVERAGED|[23]X)\b"#,
        options: .caseInsensitive
    )

    /// Returns the expected trading currency for a Yahoo Finance symbol suffix.
    static func expectedCurrency(for symbol: String) -> String? {
        let upper = symbol.uppercased()
        guard let suffix = upper.split(separator: ".").last.map(String.init) else {
            return supportsUSSymbol(symbol) ? "USD" : nil
        }
        return suffixCurrency[suffix]
    }

    static func accepts(
        symbol: String, name: String, price: Double, exchange: String,
        currency: String? = nil, volume: Double? = nil, marketCap: Double? = nil,
        minimumPrice: Double = 5
    ) -> Bool {
        guard price.isFinite, price >= minimumPrice,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              excludedName.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) == nil else {
            return false
        }
        let symbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let exchange = exchange.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let isUS = supportsUSSymbol(symbol) && usExchanges.contains(exchange)
        let isGerman = symbol.range(of: "^[A-Z0-9]{1,10}\\.DE$", options: .regularExpression) != nil
            && germanExchanges.contains(exchange)
        let isEuropean = !isUS && !isGerman && supportsYahooBars(symbol: symbol)
        guard isUS || isGerman || isEuropean else { return false }
        // Validate currency against the symbol's expected trading currency when known.
        // Bars store their actual currency; this check catches provider mismatches.
        if let currency, let expected = expectedCurrency(for: symbol) {
            guard currency.uppercased() == expected else { return false }
        }
        if let volume {
            guard volume.isFinite, volume > 0, price * volume >= 2_000_000 else { return false }
        }
        if let marketCap {
            guard marketCap.isFinite, marketCap >= 300_000_000 else { return false }
        }
        if isUS, ["-W", "-U", "-R", "-P"].contains(where: symbol.hasSuffix) { return false }
        return true
    }

    static func supportsYahooBars(symbol: String) -> Bool {
        let upper = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if supportsUSSymbol(upper) { return true }
        // European and other international Yahoo Finance suffixes
        guard let suffix = upper.split(separator: ".").last.map(String.init),
              suffix != upper else { return false }
        return suffixCurrency.keys.contains(suffix)
    }

    static func supportsUSSymbol(_ symbol: String) -> Bool {
        symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            .range(of: "^[A-Z][A-Z0-9-]{0,9}$", options: .regularExpression) != nil
    }

    static func isGermanSymbol(_ symbol: String) -> Bool {
        symbol.uppercased().hasSuffix(".DE")
    }
}
