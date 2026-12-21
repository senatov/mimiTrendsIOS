import SwiftUI

struct RadarHeader: ToolbarContent {
    let candidateCount: Int?
    let sourcesOpen: Bool
    let onToggleSources: () -> Void
    let onRefresh: () -> Void
    let onManageWatchlist: () -> Void

    var body: some ToolbarContent {
        #if os(iOS)
        ToolbarItemGroup(placement: .topBarTrailing) { actionButtons }
        #else
        ToolbarItemGroup(placement: .automatic) { actionButtons }
        #endif
    }

    private var actionButtons: some View {
        ViewThatFits(in: .horizontal) {
            controls(labels: true).fixedSize()
            controls(labels: false)
        }
    }

    private func controls(labels: Bool) -> some View {
        HStack(spacing: 6) {
            TrendsActionButton(title: "Sources", systemImage: sourcesOpen ? "sidebar.right.fill" : "sidebar.right", showsTitle: labels, glass: true, glassWidth: GlassControlSize.toolbarWidth, action: onToggleSources)
                .accessibilityLabel(sourcesOpen ? "Hide sources" : "Show sources")
                .accessibilityValue(sourcesOpen ? "Open" : "Closed")
            TrendsActionButton(title: "Refresh", systemImage: "arrow.clockwise", showsTitle: labels, glass: true, glassWidth: GlassControlSize.toolbarWidth, action: onRefresh)
                .accessibilityLabel("Refresh saved signals")
                .accessibilityValue(candidateCount.map { "\($0) EIX candidates" } ?? "Loading EIX candidates")
            watchlistButton(labels: labels)
        }
    }

    private func watchlistButton(labels: Bool) -> some View {
        TrendsActionButton(title: "Watchlist", systemImage: "star", showsTitle: labels, glass: true, glassWidth: GlassControlSize.toolbarWidth, action: onManageWatchlist)
            .accessibilityIdentifier("editWatchlistButton")
    }
}
