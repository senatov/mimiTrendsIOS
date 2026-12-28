import SwiftUI

struct ContentView: View {
    @AppStorage(InsiderMonitor.preference) private var monitorInsiders = false
    @State private var showingWatchlist = false
    @State private var tableColors = RadarTableColorStore()
    @State private var tableTypography = RadarTableTypographyStore()
    @AppStorage("selected.symbol.v1") private var radarSymbol = "ORCL"
    @AppStorage("appearance.theme.v1") private var theme = "light"
    @State private var selectedTab = "radar"

    @Environment(\.scenePhase) private var scenePhase
    @State private var hasVisitedSettings = false

    var body: some View {
        ZStack {
            RadarView(
                symbol: $radarSymbol,
                workspace: $selectedTab,
                onManageWatchlist: { showingWatchlist = true },
                onOpenProviderSettings: {
                    UserDefaults.standard.set("providers", forKey: "settings.section.v1")
                    selectedTab = "settings"
                }
            )
            .environment(\.scenePhase, selectedTab == "radar" ? scenePhase : .inactive)
            .opacity(selectedTab == "radar" ? 1 : 0)
            .allowsHitTesting(selectedTab == "radar")
            .disabled(selectedTab != "radar")
            .accessibilityHidden(selectedTab != "radar")

            if selectedTab == "events" {
                UpcomingMarketEvents(selectedSymbol: radarSymbol)
                    #if os(iOS)
                    .safeAreaInset(edge: .top, spacing: 0) {
                        WorkspaceGlassPicker(selection: $selectedTab)
                            .padding(.vertical, 4)
                            .frame(maxWidth: .infinity)
                            .background(TrendsColors.canvas)
                    }
                    #endif
            }

            if hasVisitedSettings || selectedTab == "settings" {
                SettingsView()
                    #if os(iOS)
                    .safeAreaInset(edge: .top, spacing: 0) {
                        WorkspaceGlassPicker(selection: $selectedTab)
                            .padding(.vertical, 4)
                            .frame(maxWidth: .infinity)
                            .background(TrendsColors.canvas)
                    }
                    #endif
                    .opacity(selectedTab == "settings" ? 1 : 0)
                    .allowsHitTesting(selectedTab == "settings")
                    .disabled(selectedTab != "settings")
                    .accessibilityHidden(selectedTab != "settings")
            }
        }
        .task(id: "\(monitorInsiders)|\(scenePhase == .background)") {
            await InsiderMonitor.shared.run(enabled: monitorInsiders, active: scenePhase != .background)
        }
        .onChange(of: selectedTab) { _, tab in
            if tab == "settings" { hasVisitedSettings = true }
        }
        .sheet(isPresented: $showingWatchlist) {
            WatchlistView { symbol in
                radarSymbol = symbol
                showingWatchlist = false
            }
        }
        .environment(tableColors)
        .environment(tableTypography)
        .preferredColorScheme(theme == "dark" ? .dark : theme == "light" ? .light : nil)
        #if os(macOS)
        .toolbar {
            ToolbarItem(placement: .principal) {
                WorkspaceGlassPicker(selection: $selectedTab)
            }
            .visibilityPriority(.high)
            ToolbarItem(placement: .navigation) {
                HeaderBuildBadge()
            }
            .visibilityPriority(.low)
        }
        #endif
    }
}

struct WorkspaceGlassPicker: View {
    @Binding var selection: String
    @Namespace private var glass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GlassEffectContainer(spacing: 0) {
            HStack(spacing: 3) {
                segment("Radar", icon: "waveform.path.ecg", value: "radar")
                segment("Events", icon: "calendar.badge.clock", value: "events")
                segment("Settings", icon: "gearshape", value: "settings")
            }
            .padding(3)
            .glassEffect(.regular, in: Capsule())
            .glassBackdropShadow()
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.16), value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Workspace")
    }

    private func segment(_ title: String, icon: String, value: String) -> some View {
        let selected = selection == value
        return Button {
            selection = value
        } label: {
            Label(title, systemImage: icon)
                .labelStyle(.titleAndIcon)
                .font(.body.weight(.regular))
                .imageScale(.medium)
                .foregroundStyle(Color.primary.opacity(selected ? 1 : 0.78))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                #if os(iOS)
                .frame(minWidth: 44, minHeight: GlassControlSize.height)
                #else
                .frame(minWidth: GlassControlSize.segmentWidth, minHeight: GlassControlSize.height - 6)
                #endif
                .contentShape(Capsule())
                .background {
                    if selected {
                        Color.clear
                            .glassEffect(.regular.tint(Color.accentColor.opacity(0.24)), in: Capsule())
                            .glassEffectID("selection", in: glass)
                            .glassBackdropShadow()
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("workspaceTab-\(value)")
    }
}
