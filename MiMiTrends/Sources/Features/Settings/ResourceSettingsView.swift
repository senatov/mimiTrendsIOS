#if os(macOS)
import SwiftUI

struct ResourceCardOptions: Codable, Equatable {
    var visible = true
    var interval: Double
    var graph = ""
    var line = ""
    var value = ""
    var caption = ""
    var valueSize = 26
    var captionSize = 10

    var samplingInterval: Double? {
        visible ? min(12, max(0.5, (interval * 2).rounded() / 2)) : nil
    }

    var height: CGFloat { visible ? max(54, CGFloat(valueSize + captionSize + 14)) : 0 }
    func graphColor(_ fallback: Color) -> Color { RadarColorHex.color(graph) ?? fallback }
    func lineColor(_ fallback: Color) -> Color { RadarColorHex.color(line) ?? graphColor(fallback) }
}

struct ResourceOptions: Codable, Equatable {
    var memory = ResourceCardOptions(interval: 5)
    var threads = ResourceCardOptions(interval: 10)

    var visible: Bool { memory.visible || threads.visible }
    var reservedHeight: CGFloat { visible ? max(memory.height, threads.height) + 8 : 0 }
}

@propertyWrapper
struct ResourcePreferences: DynamicProperty {
    @AppStorage("radar.resources.v1") private var data = Data()

    var wrappedValue: ResourceOptions {
        get { (try? JSONDecoder().decode(ResourceOptions.self, from: data)) ?? ResourceOptions() }
        nonmutating set {
            if let encoded = try? JSONEncoder().encode(newValue) { data = encoded }
        }
    }

    var projectedValue: Binding<ResourceOptions> {
        Binding(get: { wrappedValue }, set: { wrappedValue = $0 })
    }
}

struct ResourceSettingsView: View {
    @ResourcePreferences private var options

    var body: some View {
        SettingsPage(title: "Memory and Threads", subtitle: "Radar footer · previews use sample data") { width in
            if width >= 800 {
                HStack(alignment: .top, spacing: 16) { editors }
            } else {
                editors
            }
            Text("Each graph keeps 24 readings. Sampling pauses while Radar is inactive or the indicator is hidden.")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var editors: some View {
        ResourceCardEditor(memory: true, options: $options.memory)
        ResourceCardEditor(memory: false, options: $options.threads)
    }
}

private struct ResourceCardEditor: View {
    let memory: Bool
    @Binding var options: ResourceCardOptions
    private var title: String { memory ? "Memory" : "Threads" }
    private var base: Color { memory ? ResourceChartDrawing.footprint : ResourceChartDrawing.threads }
    private var tint: Color { options.graphColor(base) }
    private var defaults: ResourceCardOptions { memory ? ResourceOptions().memory : ResourceOptions().threads }

    var body: some View {
        SettingsGroup(title: title) {
            Toggle("Show \(title) in Radar", isOn: $options.visible).toggleStyle(.switch)
            preview.frame(width: 218).frame(maxWidth: .infinity, minHeight: 58)
            LabeledContent("Update every") {
                Picker("Update interval", selection: $options.interval) {
                    ForEach(1...24, id: \.self) { step in
                        let seconds = Double(step) / 2
                        Text("\(seconds.formatted()) s").tag(seconds)
                    }
                }
                .labelsHidden().frame(width: 104)
            }
            Divider()
            color("Graph", $options.graph, fallback: base)
            color("Line", $options.line, fallback: tint)
            color("Value", $options.value, fallback: .primary)
            color("Caption", $options.caption, fallback: tint)
            Divider()
            size("Value size", $options.valueSize, range: 18...30)
            size("Caption size", $options.captionSize, range: 8...13)
            TrendsActionButton(title: "Restore \(title) defaults", systemImage: "arrow.uturn.backward") {
                options = defaults
            }
            .disabled(options == defaults)
        }
    }

    private func size(_ label: String, _ value: Binding<Int>, range: ClosedRange<Int>) -> some View {
        Stepper(value: value, in: range) {
            LabeledContent(label) { Text("\(value.wrappedValue) pt").monospacedDigit() }
        }
    }

    private func color(_ label: String, _ hex: Binding<String>, fallback: Color) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(hex.wrappedValue.isEmpty ? "Automatic" : "#\(hex.wrappedValue)")
                .foregroundStyle(.secondary)
            ColorPicker("\(title) \(label)", selection: Binding(
                get: { RadarColorHex.color(hex.wrappedValue) ?? fallback },
                set: { if let value = RadarColorHex.hex($0) { hex.wrappedValue = value } }
            ), supportsOpacity: false).labelsHidden()
            Button("Restore \(label) color", systemImage: "arrow.uturn.backward") { hex.wrappedValue = "" }
                .labelStyle(.iconOnly)
                .buttonStyle(TrendsActionButtonStyle(compact: true))
                .disabled(hex.wrappedValue.isEmpty)
        }
    }

    private var preview: some View {
        let samples = (0..<24).map { Double(($0 * 7) % 11) }
        let line = options.lineColor(base)
        return ResourceMonitorCard(
            title: title, value: memory ? "84 MB" : "14", tint: tint, options: options,
            helpText: "", compact: false, scale: memory ? 0...112 : 5...21,
            detail: memory ? "↓ 3 MB" : nil, detailTint: ResourceChartDrawing.compressed
        ) {
            if memory {
                MemoryResourceChart(samples: samples.map { MemoryGraphSample(footprint: 78 + $0, compressed: 3) },
                                    tint: tint, lineTint: line)
            } else {
                ThreadResourceChart(samples: samples.map { ThreadGraphSample(count: 8 + $0, wasDelayed: false) },
                                    tint: tint, lineTint: line)
            }
        }
    }
}
#endif
