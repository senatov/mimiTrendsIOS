import SwiftUI

struct ScannerSettingsView: View {
    @AppStorage("radar.historyLimit.v1") private var maxResults = 15
    @AppStorage("radar.historyAgeHours.v1") private var maxAgeHours = 2

    var body: some View {
        SettingsPage(title: "Scanner", subtitle: "Current radar scope and saved results") { width in
            if width >= 900 {
                HStack(alignment: .top, spacing: 18) {
                    resultPanel
                    scopePanel
                }
            } else {
                resultPanel
                scopePanel
            }
        }
    }

    private var resultPanel: some View {
        SettingsGroup(title: "Saved signal display") {
            Stepper(value: $maxResults, in: 3...15) {
                SettingsValueRow(title: "Maximum results", value: maxResults.formatted())
            }
            .accessibilityLabel("Maximum results")
            .onAppear { maxResults = min(15, max(3, maxResults)) }
            Stepper(value: $maxAgeHours, in: 1...72) {
                SettingsValueRow(title: "Maximum signal age", value: "\(maxAgeHours) h")
            }
            .accessibilityLabel("Maximum signal age")
            Text("Radar fills gaps up to three rows with recent watch candidates when available. SAVED rows show earlier observations from the last seven days when fresh data is insufficient.")
                .font(.body.weight(.light))
                .foregroundStyle(TrendsColors.supportingInk)
        }
    }

    private var scopePanel: some View {
        SettingsGroup(title: "Current scan scope") {
            SettingsValueRow(title: "Candle signals", value: "Fresh Yahoo minute bars with reported volume")
            SettingsValueRow(title: "Historical data", value: "Saved Yahoo minute bars and daily summaries")
            SettingsValueRow(title: "Symbols", value: "Up to 255 liquid US and German shares")
            SettingsValueRow(title: "Activity", value: "Foreground only")
            Text("Radar checks completed candles for unusual upward or downward candles and sustained rises. German data is delayed and the German scan stops when Xetra is closed. L&S quotes are available separately on the chart.")
                .font(.body.weight(.light))
                .foregroundStyle(TrendsColors.supportingInk)
        }
    }
}
