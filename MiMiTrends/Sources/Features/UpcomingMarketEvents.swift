import SwiftUI

struct UpcomingMarketEvents: View {
    let selectedSymbol: String
    @State private var input = ""
    @State private var query = ""
    @State private var generation = 0
    @State private var loading = false
    @State private var report = TradingPlanService.Report()
    @State private var message = ""
    @State private var scope = [String]()
    @State private var purchasesOnly = true

    private var plans: [TradingPlan] {
        purchasesOnly ? report.plans.filter { $0.direction == .purchase } : report.plans
    }

    var body: some View {
        List {
            Section {
                Text("Upcoming Market Events").font(.title.bold()).accessibilityAddTraits(.isHeader)
                Text("Insider trading plans · SEC EDGAR").font(.headline)
                Text("A plan can change or finish early. Check the original disclosure before relying on its dates.")
                    .foregroundStyle(.secondary)
                ViewThatFits(in: .horizontal) {
                    HStack { searchField.frame(minWidth: 170); actions }
                    VStack(alignment: .leading) { searchField; actions }
                }
                Toggle("Planned purchases only", isOn: $purchasesOnly).toggleStyle(.switch)
                if !scope.isEmpty {
                    Text("US tickers: " + scope.joined(separator: ", ")).font(.callout)
                }
                if loading {
                    HStack { ProgressView().controlSize(.small); Text("Checking SEC filings…") }
                }
                if !message.isEmpty { Text(message).foregroundStyle(.secondary).font(.callout) }
            }
            if !loading && plans.isEmpty {
                Section {
                    Text(report.checked == 0 ? "No filings verified" :
                            (purchasesOnly ? "No planned purchases identified" : "No matching plans identified"))
                        .font(.headline)
                    if purchasesOnly && !report.plans.isEmpty {
                        Button("Show all disclosures (\(report.plans.count))") { purchasesOnly = false }
                            .buttonStyle(TrendsActionButtonStyle())
                    }
                }
            }
            ForEach(plans) { plan in
                Section { TradingPlanRow(plan: plan) }
            }
            Section("Coverage") {
                Text("Checks up to three recent 10-Q or 10-K reports per US ticker and two recent 8-K announcements (items 7.01 or 8.01). Without an expiry, plans stay visible for 30 days or through a later stated opening date. Coverage is partial and execution is unverified.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Upcoming Market Events")
        .task(id: generation) { await refresh() }
    }

    private var searchField: some View {
        TextField("US ticker", text: $input)
            .autocorrectionDisabled()
            .textFieldStyle(.roundedBorder)
            .onSubmit { search() }
    }

    @ViewBuilder private var actions: some View {
        TrendsActionButton(title: "Check", systemImage: "magnifyingglass") { search() }
            .disabled(!MarketCandidateFilter.supportsUSSymbol(input))
        TrendsActionButton(title: "Selected + Watchlist", systemImage: "arrow.clockwise") {
            input = ""
            query = ""
            generation += 1
        }
    }

    private func search() {
        guard MarketCandidateFilter.supportsUSSymbol(input) else { return }
        query = input.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        generation += 1
    }

    private func refresh() async {
        loading = true
        message = ""
        report = .init()
        scope = []
        defer { if !Task.isCancelled { loading = false } }
        do {
            let symbols = query.isEmpty ? try await TradingPlanService.shared.symbols(selected: selectedSymbol) : [query]
            try Task.checkCancellation()
            scope = symbols
            guard !symbols.isEmpty else { message = "Enter a US ticker or add one to your watchlist."; return }
            let result = try await TradingPlanService.shared.scan(symbols)
            try Task.checkCancellation()
            report = result
            var lines = ["Filings checked: \(result.checked) · Purchases: \(result.plans.filter { $0.direction == .purchase }.count) · Total: \(result.plans.count)"]
            if result.failures > 0 { lines.append("Incomplete results. Failed checks: \(result.failures).") }
            if result.paused { lines.append("SEC access paused. Retry in five minutes.") }
            if !result.missing.isEmpty { lines.append("No SEC ticker match: " + result.missing.joined(separator: ", ")) }
            message = lines.joined(separator: "\n")
        } catch {
            if !Task.isCancelled { message = "Check failed. " + error.localizedDescription }
        }
    }
}

private struct TradingPlanRow: View {
    let plan: TradingPlan

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(plan.symbol) · \(plan.direction.title)").font(.headline)
            Text(plan.person).font(.title3.weight(.medium))
            if !plan.role.isEmpty { Text(plan.role).foregroundStyle(.secondary) }
            if !plan.amount.isEmpty { LabeledContent("Disclosed quantity", value: plan.amount) }
            if !plan.adopted.isEmpty { LabeledContent("Adopted", value: plan.adopted) }
            LabeledContent("Filed", value: plan.filed)
            if !plan.earliest.isEmpty { LabeledContent("First window reported", value: plan.earliest) }
            LabeledContent("Expires", value: plan.expires.isEmpty ? "Not identified" : plan.expires)
            DisclosureGroup("Source excerpt") { Text(plan.excerpt).textSelection(.enabled) }
            Link("Open SEC \(plan.form)", destination: plan.source)
        }
        .padding(.vertical, 6)
    }
}
