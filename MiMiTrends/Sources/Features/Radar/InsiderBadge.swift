import SwiftUI

struct InsiderBadge: View {
    let filings: [InsiderTrade]
    let currencyRates: DisplayCurrencyRates?
    let displayCurrency: String
    @State private var showsDetails = false

    private var title: String {
        if Set(filings.map(\.side)).count > 1 { return "Buy & sell" }
        return filings.first?.side == .buy ? "Insider buy" : "Insider sell"
    }

    var body: some View {
        if let latest = filings.first {
            Button { showsDetails = true } label: {
                Label(title, systemImage: "doc.text.magnifyingglass")
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    #if os(iOS)
                    .frame(minHeight: 44)
                    #endif
                    .contentShape(Rectangle())
            }
            .buttonStyle(TrendsActionButtonStyle(tint: .accentColor, compact: true, tiny: true))
            .accessibilityLabel("\(latest.symbol) · \(title) · \(filings.count) disclosures")
            .help("View disclosed trades from the last 24 hours")
            .sheet(isPresented: $showsDetails) {
                InsiderDetails(symbol: latest.symbol, filings: filings,
                               currencyRates: currencyRates, displayCurrency: displayCurrency)
            }
        }
    }
}

private struct InsiderDetails: View {
    let symbol: String
    let filings: [InsiderTrade]
    let currencyRates: DisplayCurrencyRates?
    let displayCurrency: String
    @Environment(\.dismiss) private var dismiss

    /// SEC Form 4 prices are always reported in USD. Convert for display.
    private func displayPrice(_ trade: InsiderTrade) -> String {
        let price = NSDecimalNumber(decimal: trade.price).doubleValue
        let value = NSDecimalNumber(decimal: trade.value).doubleValue
        guard let rates = currencyRates,
              let convertedPrice = rates.convert(price, from: "USD", to: displayCurrency),
              let convertedValue = rates.convert(value, from: "USD", to: displayCurrency)
        else {
            return "\(trade.shares.formatted()) shares × \(price.formatted(.currency(code: "USD"))) · \(value.formatted(.currency(code: "USD")))"
        }
        return "\(trade.shares.formatted()) shares × \(convertedPrice.formatted(.currency(code: displayCurrency).precision(.fractionLength(2)))) · \(convertedValue.formatted(.currency(code: displayCurrency).precision(.fractionLength(0))))"
    }

    var body: some View {
        NavigationStack {
            List {
                Text("Form 4 disclosures from InsiderHawk over the past 24 hours. These are not price signals. Prices converted from USD using ECB reference rates.")
                    .foregroundStyle(.secondary)
                ForEach(filings) { trade in
                    Section {
                        Text(trade.company).font(.headline)
                        if let role = trade.role { Text(role) }
                        Text(displayPrice(trade))
                        LabeledContent("Trade date", value: trade.traded)
                        LabeledContent("Filed", value: trade.filed.formatted())
                        LabeledContent("First seen", value: trade.firstSeen.formatted())
                        if trade.plan { Text("Rule 10b5-1 trading plan") }
                        Link("SEC Form 4 · \(trade.id.prefix(20))", destination: trade.documentURL)
                        Link("InsiderHawk · \(trade.side.rawValue.capitalized)s", destination: trade.side.url)
                    } header: {
                        Text("\(trade.side.rawValue.capitalized) · \(trade.owner)")
                    }
                }
            }
            .navigationTitle("\(symbol) Insider Trades")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 380)
        #endif
    }
}
