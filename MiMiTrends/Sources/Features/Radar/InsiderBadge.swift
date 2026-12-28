import SwiftUI

struct InsiderBadge: View {
    let filings: [InsiderTrade]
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
                InsiderDetails(symbol: latest.symbol, filings: filings)
            }
        }
    }
}

private struct InsiderDetails: View {
    let symbol: String
    let filings: [InsiderTrade]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Text("Form 4 disclosures from InsiderHawk over the past 24 hours. These are not price signals.")
                    .foregroundStyle(.secondary)
                ForEach(filings) { trade in
                    Section {
                        Text(trade.company).font(.headline)
                        if let role = trade.role { Text(role) }
                        Text("\(trade.shares.formatted()) shares × $\(trade.price.formatted(.number))")
                        LabeledContent("Reported value", value: trade.value.formatted(.currency(code: "USD")))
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
