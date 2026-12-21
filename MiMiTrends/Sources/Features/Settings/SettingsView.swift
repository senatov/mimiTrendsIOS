import SwiftUI

struct SettingsView: View {
    @AppStorage("settings.section.v1") private var selectedSection = SettingsSection.scanner.rawValue

    private var sectionSelection: Binding<String?> {
        Binding(
            get: { selectedSection },
            set: { if let section = $0 { selectedSection = section } }
        )
    }

    var body: some View {
        NavigationSplitView {
            List(selection: sectionSelection) {
                Section {
                    ForEach(SettingsSection.allCases) { section in
                        NavigationLink(value: section.rawValue) {
                            Label(section.title, systemImage: section.symbol)
                                .font(SettingsTypography.label)
                                .foregroundStyle(selectedSection == section.rawValue ? .white : .primary)
                        }
                        .listRowBackground(selectedSection == section.rawValue ? Color.blue : Color.clear)
                    }
                } header: {
                    Text("Preferences")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 300)
        } detail: {
            switch SettingsSection(rawValue: selectedSection) ?? .scanner {
            case .scanner:
                ScannerSettingsView()
            case .rapidMoves:
                RadarScanSettingsView()
            case .chartLinks:
                Form { ChartSitePicker() }
                    .formStyle(.grouped)
            case .providers:
                SourceCredentialsView()
            case .currency:
                CurrencySettingsView()
            case .appearance:
                AppearanceSettingsView()
            case .tableColors:
                TableColorSettingsView()
            #if os(macOS)
            case .resources: ResourceSettingsView()
            #endif
            }
        }
        .navigationSplitViewStyle(.balanced)
    }
}

private enum SettingsSection: String, CaseIterable, Identifiable {
    case scanner, rapidMoves, chartLinks, providers, currency, appearance, tableColors

    #if os(macOS)
    case resources
    #endif

    var id: String { rawValue }

    var title: String {
        switch self {
        case .scanner: "Scanner"
        case .rapidMoves: "Rapid moves"
        case .chartLinks: "Chart links"
        case .providers: "Market data providers"
        case .currency: "Currency"
        case .appearance: "Appearance"
        case .tableColors: "Color Table"
        #if os(macOS)
        case .resources: "Memory and Threads"
        #endif
        }
    }

    var symbol: String {
        switch self {
        case .scanner: "line.3.horizontal.decrease.circle"
        case .rapidMoves: "waveform.path.ecg"
        case .chartLinks: "globe"
        case .providers: "antenna.radiowaves.left.and.right"
        case .currency: "eurosign.circle"
        case .appearance: "paintpalette"
        case .tableColors: "tablecells"
        #if os(macOS)
        case .resources: "gauge.with.dots.needle.67percent"
        #endif
        }
    }
}

struct ChartSitePicker: View {
    @AppStorage(RadarChartProvider.preferenceKey) private var chartProvider = RadarChartProvider.yahoo

    var body: some View {
        SettingsGroup(title: "Instrument chart links", compact: true) {
            Picker("Default chart site", selection: $chartProvider) {
                ForEach(RadarChartProvider.allCases) { provider in
                    Text(provider.rawValue).tag(provider)
                }
            }
            .pickerStyle(.menu)
            Text("Radar and Candidates list the default site first with a star. Opening another site keeps this preference. Lang & Schwarz and Tradegate BSX require an ISIN and may show a different trading venue.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}
