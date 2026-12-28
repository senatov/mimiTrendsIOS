import SwiftUI

struct RadarScanSettingsView: View {
    @AppStorage(InsiderMonitor.preference) private var enabled = false
    @State private var draft = RadarScanPreferences()
    @State private var saved = RadarScanPreferences()
    @State private var message: String?
    @State private var didLoad = false

    var body: some View {
        SettingsPage(title: "Rapid moves", subtitle: "Thresholds for confirmed price changes") { width in
            section("Insider trades") {
                Toggle("Check InsiderHawk buys and sells every 30 minutes", isOn: $enabled)
                Text("Checks the latest tables at launch and while active. InsiderHawk requires prior written consent for automated access.")
                    .foregroundStyle(.secondary)
                Link("InsiderHawk terms", destination: URL(string: "https://insiderhawk.com/terms")!)
                if enabled { Text(InsiderMonitor.shared.status).textSelection(.enabled) }
            }
            if width >= 900 {
                HStack(alignment: .top, spacing: 18) {
                    VStack(spacing: 18) {
                        crashGroup
                        riseGroup
                    }
                    .frame(maxWidth: .infinity)
                    VStack(spacing: 18) {
                        sustainedGroup
                        qualityGroup
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                crashGroup
                riseGroup
                sustainedGroup
                qualityGroup
            }
        }
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            saved = RadarScanPreferencesStore.load()
            draft = saved
        }
    }

    private var crashGroup: some View {
        section("Very sharp drops") {
            Text(crashDescription)
                .font(.body.weight(.light))
                .foregroundStyle(TrendsColors.supportingInk)
            doubleRow("Short-window drop", value: $draft.crashPercent, range: 0.05...20, step: 0.05, unit: "%")
            intRow("Short window", value: $draft.crashWindowMinutes, range: 4...15, unit: "min")
            doubleRow("Long-window drop", value: $draft.sustainedCrashPercent, range: 0.05...20, step: 0.05, unit: "%")
            intRow("Long window", value: $draft.sustainedCrashWindowMinutes, range: 5...30, unit: "min")
        }
    }

    private var crashDescription: String {
        "The short drop threshold also applies to a single red candle. Radar also detects a pullback that retraces at least half the preceding rise. Volume is optional."
    }

    private var riseGroup: some View {
        section("Sharp rises") {
            Text("Sharp bodies and rebounds must rank in the top 2% of earlier moves of the same duration. A rebound must recover at least half the preceding drop.")
                .font(.body.weight(.light))
                .foregroundStyle(TrendsColors.supportingInk)
            doubleRow("Minimum rise", value: $draft.risePercent, range: 0.05...20, step: 0.05, unit: "%")
            intRow("Rebound and quote window", value: $draft.riseWindowMinutes, range: 3...15, unit: "min")
        }
    }

    private var sustainedGroup: some View {
        section("Smooth upward trend") {
            Text("At least two thirds of five-minute intervals must rise, with gains in both halves of the window. Radar compares the move with earlier five-minute volatility and limits pullbacks.")
                .font(.body.weight(.light))
                .foregroundStyle(TrendsColors.supportingInk)
            doubleRow("Minimum rise", value: $draft.sustainedMovePercent, range: 0.1...20, step: 0.1, unit: "%")
            intRow("Trend window", value: $draft.sustainedMoveWindowMinutes, range: 30...360, unit: "min")
            doubleRow("Maximum pullback", value: $draft.smoothRiseMaximumPullbackPercent, range: 0.1...5, step: 0.05, unit: "%")
        }
    }

    private var qualityGroup: some View {
        section("Shared quality checks") {
            doubleRow("Minimum price", value: $draft.minimumPrice, range: 0...10_000, step: 0.5, unit: "")
            Text("Saved thresholds apply to the next automatic candle scan.")
                .font(.body.weight(.light))
                .foregroundStyle(TrendsColors.supportingInk)
            HStack {
                TrendsActionButton(title: "Save thresholds", systemImage: "checkmark") { save() }
                    .disabled(draft == saved)
                TrendsActionButton(title: "Restore defaults", systemImage: "arrow.uturn.backward") {
                    draft = RadarScanPreferences()
                }
            }
            if let message {
                Text(message).font(.body.weight(.light)).foregroundStyle(TrendsColors.supportingInk)
            }
        }
    }

    private func section<Content: View>(
        _ title: String, @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        SettingsGroup(title: title) { content() }
    }

    private func save() {
        do {
            try RadarScanPreferencesStore.save(draft)
            saved = draft.validated
            draft = saved
            message = "Thresholds saved on this device."
        } catch {
            message = "Could not save scanner thresholds."
        }
    }

    private func doubleRow(
        _ title: String, value: Binding<Double>, range: ClosedRange<Double>,
        step: Double, unit: String
    ) -> some View {
        Stepper(value: value, in: range, step: step) {
            HStack {
                Text(title)
                Spacer()
                Text("\(value.wrappedValue.formatted(.number.precision(.fractionLength(step < 1 ? 2 : 0)))) \(unit)")
                    .monospacedDigit()
                    .foregroundStyle(TrendsColors.supportingInk)
            }
        }
        .accessibilityLabel(title)
    }

    private func intRow(
        _ title: String, value: Binding<Int>, range: ClosedRange<Int>, unit: String
    ) -> some View {
        Stepper(value: value, in: range) {
            HStack {
                Text(title)
                Spacer()
                Text("\(value.wrappedValue) \(unit)")
                    .monospacedDigit()
                    .foregroundStyle(TrendsColors.supportingInk)
            }
        }
        .accessibilityLabel(title)
    }
}
