import Foundation

struct MinuteBar: Codable, Equatable, Sendable {
    let symbol: String
    let minuteEpochSeconds: Int64
    let open: Double
    let high: Double
    let low: Double
    let close: Double
    let volume: Double
    let volumeStatus: VolumeStatus
    let currency: String

    /// Returns the default currency for a symbol when no explicit currency is known.
    /// Uses the exchange-suffix mapping from MarketCandidateFilter.
    static func defaultCurrency(for symbol: String) -> String {
        MarketCandidateFilter.expectedCurrency(for: symbol) ?? "USD"
    }

    private static func normalizedCurrency(_ currency: String?, for symbol: String) -> String {
        let normalized = currency?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
        return normalized.isEmpty ? defaultCurrency(for: symbol).uppercased() : normalized
    }

    init(
        symbol: String,
        minuteEpochSeconds: Int64,
        open: Double,
        high: Double,
        low: Double,
        close: Double,
        volume: Double,
        volumeStatus: VolumeStatus = .reported,
        currency: String? = nil
    ) {
        self.symbol = symbol
        self.minuteEpochSeconds = minuteEpochSeconds
        self.open = open
        self.high = high
        self.low = low
        self.close = close
        self.volume = volume
        self.volumeStatus = volumeStatus
        self.currency = Self.normalizedCurrency(currency, for: symbol)
    }

    /// Decodes bars written before the `currency` field existed, deriving it from the symbol.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        symbol = try container.decode(String.self, forKey: .symbol)
        minuteEpochSeconds = try container.decode(Int64.self, forKey: .minuteEpochSeconds)
        open = try container.decode(Double.self, forKey: .open)
        high = try container.decode(Double.self, forKey: .high)
        low = try container.decode(Double.self, forKey: .low)
        close = try container.decode(Double.self, forKey: .close)
        volume = try container.decode(Double.self, forKey: .volume)
        volumeStatus = try container.decode(VolumeStatus.self, forKey: .volumeStatus)
        currency = Self.normalizedCurrency(
            try container.decodeIfPresent(String.self, forKey: .currency), for: symbol
        )
    }

    var isValid: Bool {
        minuteEpochSeconds % 60 == 0 &&
            volume.isFinite && volume >= 0 &&
            (volumeStatus != .reported || volume > 0) &&
            open.isFinite && open > 0 &&
            high.isFinite && low.isFinite && close.isFinite && close > 0 &&
            high >= max(open, close, low) &&
            low <= min(open, close, high)
    }
}
