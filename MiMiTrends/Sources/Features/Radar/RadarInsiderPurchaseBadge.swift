import SwiftUI

struct RadarInsiderPurchaseBadge: View {
    let filings: [EDGARInsiderFiling]
    @State private var showsDetails = false

    var body: some View {
        if let latest = filings.first {
            Button {
                showsDetails = true
            } label: {
                Label("Insider buy", systemImage: "doc.text.magnifyingglass")
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    #if os(iOS)
                    .frame(minHeight: 44)
                    #endif
                    .contentShape(Rectangle())
            }
            .buttonStyle(TrendsActionButtonStyle(tint: .accentColor, compact: true, tiny: true))
            .accessibilityLabel("SEC insider purchases for \(latest.symbol)")
            .accessibilityHint("Show disclosed purchase details, not a Radar signal")
            .accessibilityIdentifier("radarInsiderPurchases")
            .help("Public Form 4 purchases in the past seven days. These are not Radar signals.")
            .sheet(isPresented: $showsDetails) {
                RadarInsiderPurchaseDetails(symbol: latest.symbol, filings: filings)
            }
        }
    }
}

private struct RadarInsiderPurchaseDetails: View {
    let symbol: String
    let filings: [EDGARInsiderFiling]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Text("SEC Form 4 purchase disclosures from the past seven days. "
                     + "Purchases can be on the market or privately negotiated. This is not a Radar signal.")
                    .foregroundStyle(.secondary)
                ForEach(filings) { filing in
                    Section {
                        Text(filing.openInsiderCompany == nil ? "Source: SEC EDGAR" : "Source: OpenInsider · HTTP summary")
                            .font(.caption).foregroundStyle(.secondary)
                        ForEach(filing.purchases) { trade in
                            VStack(alignment: .leading, spacing: 4) {
                                if !trade.security.isEmpty { Text(trade.security).font(.headline) }
                                Text("\(trade.shares.formatted()) shares × \(trade.price.formatted(.number))")
                                    .monospacedDigit()
                                Text("Reported value: \(trade.value.formatted(.number.precision(.fractionLength(2))))")
                                    .monospacedDigit()
                                Text("Trade date: \(trade.tradeDate)").foregroundStyle(.secondary)
                                ForEach(Array(trade.notes.enumerated()), id: \.offset) { _, note in
                                    Text(note).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                        LabeledContent("EDGAR accepted") {
                            Text(filing.acceptedAt, format: .dateTime.month().day().hour().minute().timeZone())
                        }
                        LabeledContent("First seen by MiMiTrends") {
                            Text(filing.firstSeenAt, format: .dateTime.month().day().hour().minute().timeZone())
                        }
                        if filing.isTradingPlan { Text("Disclosed as a Rule 10b5-1 trading plan") }
                        Link(filing.isAmendment ? "Open amended Form 4/A" : "Open original Form 4",
                             destination: filing.documentURL)
                    } header: {
                        Text(filing.owners.isEmpty ? "Reporting owner" : filing.owners.joined(separator: " · "))
                    }
                }
            }
            .navigationTitle("\(symbol) Insider Purchases")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 380)
        #endif
    }
}
