import SwiftUI

struct RadarSourcePanel: View {
    @Environment(\.pixelLength) private var pixel
    @Environment(RadarTableColorStore.self) private var tableColors
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let lsStatus: LSCandidateStatus?
    let marketCycle: MarketRadarCycle?
    @AppStorage("radar.sourcesHeightRatio.v1") private var savedSourcesRatio = -1.0
    @GestureState private var dividerOffset: CGFloat = 0
    @State private var candidateSearch = ""

    var body: some View {
        GeometryReader { geometry in
            if marketCycle != nil, !dynamicTypeSize.isAccessibilitySize,
               RadarPaneLayout.canSplitSources(totalHeight: geometry.size.height) {
                splitPanels(totalHeight: geometry.size.height)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        sourceSummary.trendsPanel()
                        if marketCycle != nil { candidates(scrollsList: false) }
                    }
                }
            }
        }
    }

    private func splitPanels(totalHeight: CGFloat) -> some View {
        let available = totalHeight - RadarPaneLayout.sourceHandleSize
        let height = sourcesHeight(available: available, offset: dividerOffset)
        return VStack(spacing: 0) {
            ScrollView { sourceSummary }
                .trendsPanel()
                .frame(height: height)
                .clipped()
            RadarSplitHandle(
                axis: .rows, value: Double(height / available),
                label: "Resize Sources and Scanner Candidates", size: RadarPaneLayout.sourceHandleSize,
                dragOffset: $dividerOffset,
                onFinish: { offset in
                    savedSourcesRatio = Double(sourcesHeight(available: available, offset: offset) / available)
                },
                onAdjust: { direction in
                    savedSourcesRatio = Double(sourcesHeight(available: available, offset: CGFloat(direction * 30)) / available)
                }
            )
            candidates(scrollsList: true)
                .frame(height: available - height)
        }
    }

    private func sourcesHeight(available: CGFloat, offset: CGFloat) -> CGFloat {
        RadarPaneLayout.sourcesHeight(availableHeight: available, ratio: savedSourcesRatio, offset: offset)
    }

    private var sourceSummary: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Sources")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
            Rectangle().fill(tableColor(.sourceGrid)).frame(height: pixel).accessibilityHidden(true)
            RadarSourceTable(sources: telemetrySources)
            if let status = lsStatus, !status.quoteMoves.isEmpty {
                Rectangle().fill(tableColor(.sourceGrid)).frame(height: pixel).accessibilityHidden(true)
                Text("L&S quote movements · no trade volume")
                    .font(.caption.weight(.semibold))
                ForEach(Array(status.quoteMoves.prefix(5)), id: \.symbol) { move in
                    let id = String(move.symbol.dropFirst(3))
                    let name = status.quotes.first(where: { $0.identifier == id })?.name ?? id
                    let observed = Date(timeIntervalSince1970: Double(move.signalEpochMillis) / 1_000)
                    Text("\(name) · \(move.windowChangePercent, specifier: "%+.2f")% · \(move.signalWindowLabel) · \(observed.formatted(date: .omitted, time: .standard))")
                        .font(.caption.monospacedDigit())
                }
                Text("Bid/ask quotes from L&S, not Xetra trades. Times and availability depend on the source.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .foregroundStyle(tableColor(.sourceBodyText))
        .background(tableColor(.sourceTableFill), in: RoundedRectangle(cornerRadius: 10))
    }

    private func candidates(scrollsList: Bool) -> some View {
        RadarScannerDiagnostics(
            candidates: marketCycle?.candidates ?? [],
            progress: marketCycle?.progress,
            scrollsList: scrollsList, search: $candidateSearch
        )
    }

    private var telemetrySources: [RadarTelemetrySource] {
        [
            RadarTelemetrySource(
                name: "TradingView candidates",
                website: MarketProvider.tradingView.accountURL,
                status: marketStatus(marketCycle?.tradingView),
                statusColor: marketColor(marketCycle?.tradingView),
                dotColor: marketColor(marketCycle?.tradingView),
                received: marketCycle?.tradingView.received,
                valid: marketCycle?.candidates.count,
                requests: marketCycle?.tradingView.operations,
                errors: marketCycle?.tradingView.errors,
                errorDetails: marketCycle?.tradingView.lastErrorMessage
            ),
            RadarTelemetrySource(
                name: "Yahoo candles",
                website: MarketProvider.yahoo.accountURL,
                status: yahooStatus,
                statusColor: yahooColor, dotColor: yahooColor,
                received: marketCycle?.progress.processed,
                valid: marketCycle?.progress.successful,
                requests: marketCycle?.progress.processed,
                errors: marketCycle?.progress.errors,
                errorDetails: marketCycle?.progress.issues.joined(separator: "\n")
            ),
            RadarTelemetrySource(
                name: "Lang & Schwarz",
                website: MarketProvider.langSchwarz.accountURL,
                status: lsStatus == nil ? "CONNECTING" : lsFreshCount > 0 ? "EUR QUOTES" : "NO FRESH QUOTES",
                statusColor: lsFreshCount > 0 ? tableColor(.sourceActive) : tableColor(.sourceInactive),
                dotColor: lsFreshCount > 0 ? tableColor(.sourceActive) : tableColor(.sourceInactive),
                received: lsStatus?.quotes.count, valid: lsStatus.map { _ in lsFreshCount },
                requests: lsStatus?.requestCount, errors: lsStatus?.errorCount
            )
        ]
    }

    private var yahooStatus: String {
        if let until = marketCycle?.yahooCooldownUntil, Date() < until { return "RATE LIMITED" }
        guard let marketCycle else { return "CONNECTING" }
        return marketCycle.progress.successful > 0 ? "ONLINE" : "WAITING"
    }

    private var yahooColor: Color {
        yahooStatus == "RATE LIMITED" ? tableColor(.sourceAttention) :
            (yahooStatus == "ONLINE" ? tableColor(.sourceActive) : tableColor(.sourceInactive))
    }

    private func tableColor(_ role: RadarTableColorRole) -> Color {
        tableColors.color(role, dark: colorScheme == .dark)
    }

    private func marketStatus(_ totals: RadarSourceTotals?) -> String {
        guard let totals else { return "CONNECTING" }
        if totals.errors > 0, totals.valid == 0 { return "ATTENTION" }
        return totals.valid > 0 ? "ONLINE" : "WAITING"
    }

    private func marketColor(_ totals: RadarSourceTotals?) -> Color {
        guard let totals else { return tableColor(.sourceInactive) }
        if totals.errors > 0, totals.valid == 0 { return tableColor(.sourceAttention) }
        return totals.valid > 0 ? tableColor(.sourceActive) : tableColor(.sourceInactive)
    }

    private var lsFreshCount: Int {
        lsStatus?.freshCount(atMillis: Int64(Date().timeIntervalSince1970 * 1_000)) ?? 0
    }

}
