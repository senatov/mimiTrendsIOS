import SwiftUI

struct ProviderSettingsPanel: View {
    let width: CGFloat
    @State private var drafts: [ProviderEndpoint: String] = [:]
    @State private var checks: [ProviderEndpoint: String] = [:]
    @State private var savingMessage: String?
    @AppStorage("provider.configurationRevision.v1") private var providerConfigurationRevision = 0
    @AppStorage("provider.healthRevision.v1") private var providerHealthRevision = 0

    @AppStorage(RadarChartProvider.preferenceKey) private var chartProvider = RadarChartProvider.yahoo

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Provider setup")
                        .font(SettingsTypography.sectionTitle)
                        .foregroundStyle(.indigo)
                    Text("Each provider's addresses, credentials and options are grouped together.")
                        .font(.callout)
                        .foregroundStyle(.primary.opacity(0.72))
                }
                Spacer(minLength: 12)
                TrendsActionButton(title: "Save URLs", systemImage: "checkmark") { save() }
            }
            SettingsGroup(title: "Instrument chart links", compact: true) {
                Picker("Chart provider", selection: $chartProvider) {
                    ForEach(RadarChartProvider.allCases) { provider in
                        Text(provider.rawValue).tag(provider)
                    }
                }
                .pickerStyle(.menu)
                Text("Open the chart from a stock’s context menu in Radar or Candidates. Lang & Schwarz and Tradegate BSX require an ISIN and can show a different trading venue.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if width >= 980 {
                HStack(alignment: .top, spacing: 8) {
                    providerGroup("TradingView", detail: "Volatile, liquid shares · page URLs for fallback",
                                  provider: .tradingView, endpoints: [.tradingViewGermany, .tradingViewUS])
                    VStack(spacing: 6) {
                        providerGroup("Yahoo Finance", detail: "Minute candles and signal confirmation",
                                      provider: .yahoo, endpoints: [])
                        providerGroup("Lang & Schwarz", detail: "Separate bid/ask quotes",
                                      provider: .langSchwarz,
                                      endpoints: [.langSchwarzGermany, .langSchwarzStoxx, .langSchwarzEurope])
                    }
                }
            } else {
                VStack(spacing: 6) {
                    providerGroup("TradingView", detail: "Volatile, liquid shares · page URLs for fallback",
                                  provider: .tradingView, endpoints: [.tradingViewGermany, .tradingViewUS])
                    providerGroup("Yahoo Finance", detail: "Minute candles and signal confirmation",
                                  provider: .yahoo, endpoints: [])
                    providerGroup("Lang & Schwarz", detail: "Separate bid/ask quotes",
                                  provider: .langSchwarz,
                                  endpoints: [.langSchwarzGermany, .langSchwarzStoxx, .langSchwarzEurope])
                }
            }
            #if os(macOS) && (DEBUG || DEVELOPER_ID_DMG)
            ScalableCLISettings()
            #endif
            if let savingMessage {
                Label(savingMessage, systemImage: "checkmark.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear {
            ProviderEndpointStore.removeUnusedLegacyValues()
            for endpoint in Self.visibleEndpoints {
                drafts[endpoint] = ProviderEndpointStore.url(for: endpoint).absoluteString
            }
        }
    }

    private func providerGroup(
        _ title: String,
        detail: String,
        provider: MarketProvider,
        endpoints: [ProviderEndpoint]
    ) -> some View {
        SettingsGroup(title: title, compact: true) {
            HStack(spacing: 6) {
                Circle().fill(providerIsHealthy(provider) ? Color.green : Color.red).frame(width: 8, height: 8)
                Text(providerStatus(provider).uppercased())
                    .font(.caption.weight(.medium))
                    .foregroundStyle(providerIsHealthy(provider) ? Color.primary.opacity(0.78) : Color.red)
                Spacer()
                Toggle("Enabled", isOn: enabledBinding(provider))
                    .labelsHidden()
                    .accessibilityLabel("Enable \(provider.title)")
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.primary.opacity(0.72))
                    .multilineTextAlignment(.trailing)
            }
            ForEach(endpoints) { endpoint in
                ProviderEndpointRow(
                    endpoint: endpoint,
                    value: Binding(
                        get: { drafts[endpoint] ?? endpoint.defaultURL },
                        set: {
                            drafts[endpoint] = $0
                            checks[endpoint] = nil
                            savingMessage = nil
                        }
                    ),
                    status: checks[endpoint] ?? defaultStatus,
                    check: { check(endpoint) }
                )
            }
        }
    }

    private static let visibleEndpoints: [ProviderEndpoint] = [
        .tradingViewGermany, .tradingViewUS,
        .langSchwarzGermany, .langSchwarzStoxx, .langSchwarzEurope
    ]

    private var defaultStatus: String { "Not checked" }

    private func check(_ endpoint: ProviderEndpoint) {
        let value = drafts[endpoint] ?? endpoint.defaultURL
        checks[endpoint] = "Checking…"
        Task {
            do {
                let result = try await ProviderEndpointChecker().check(value, for: endpoint)
                guard drafts[endpoint] == value else { return }
                checks[endpoint] = result
            } catch {
                guard drafts[endpoint] == value else { return }
                checks[endpoint] = error.localizedDescription
            }
        }
    }

    private func save() {
        do {
            for endpoint in Self.visibleEndpoints {
                _ = try ProviderEndpointStore.validate(drafts[endpoint] ?? endpoint.defaultURL, for: endpoint)
            }
            for endpoint in Self.visibleEndpoints {
                try ProviderEndpointStore.save(drafts[endpoint] ?? endpoint.defaultURL, for: endpoint)
            }
            savingMessage = "Addresses saved. Active adapters use them on the next request."
            UserDefaults.standard.set(
                UserDefaults.standard.integer(forKey: "provider.configurationRevision.v1") + 1,
                forKey: "provider.configurationRevision.v1"
            )
        } catch {
            savingMessage = error.localizedDescription
        }
    }

    private func enabledBinding(_ provider: MarketProvider) -> Binding<Bool> {
        Binding(
            get: { MarketProviderAccess.isEnabled(provider) },
            set: { enabled in
                MarketProviderAccess.setEnabled(enabled, for: provider)
            }
        )
    }

    private func providerStatus(_ provider: MarketProvider) -> String {
        _ = providerConfigurationRevision
        _ = providerHealthRevision
        return MarketProviderAccess.isEnabled(provider) ? MarketProviderAccess.health(provider) : "Disabled"
    }

    private func providerIsHealthy(_ provider: MarketProvider) -> Bool {
        MarketProviderAccess.isEnabled(provider) && MarketProviderAccess.health(provider) == "Connected"
    }

}

private struct ProviderEndpointRow: View {
    let endpoint: ProviderEndpoint
    @Binding var value: String
    let status: String
    let check: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(endpoint.title).font(SettingsTypography.label).foregroundStyle(.primary)
            HStack(spacing: 6) {
                TextField(endpoint.title, text: $value)
                    .settingsInputEmphasis()
                    .font(SettingsTypography.url)
                    .foregroundStyle(SettingsColors.url)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                    .accessibilityLabel("\(endpoint.title) URL")
                TrendsActionButton(title: "Check", systemImage: "checkmark.circle", action: check)
            }
            Text(status)
                .font(.caption)
                .foregroundStyle(.primary.opacity(0.72))
        }
    }
}
