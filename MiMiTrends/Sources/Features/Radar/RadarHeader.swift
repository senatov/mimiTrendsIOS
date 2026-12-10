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
        Group {
            TrendsActionButton(title: "Sources", systemImage: "sidebar.right", showsTitle: false, action: onToggleSources)
                .accessibilityLabel(sourcesOpen ? "Hide sources" : "Show sources")
                .accessibilityValue(sourcesOpen ? "Open" : "Closed")
            TrendsActionButton(title: "Refresh", systemImage: "arrow.clockwise", showsTitle: false, action: onRefresh)
                .accessibilityLabel("Refresh saved signals")
                .accessibilityValue(candidateCount.map { "\($0) EIX candidates" } ?? "Loading EIX candidates")
            watchlistButton
        }
    }

    private var watchlistButton: some View {
        TrendsActionButton(title: "Edit watchlist", systemImage: "star", showsTitle: false, action: onManageWatchlist)
            .accessibilityIdentifier("editWatchlistButton")
    }
}
