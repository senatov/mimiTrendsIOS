#if os(macOS)
import SwiftUI

// Card geometry and chart drawing adapted from MiMiNavigator.
struct RadarResourceFooter: View {
    var options = ResourceOptions()

    @Environment(\.scenePhase) private var scenePhase
    @Environment(RadarResourceHistory.self) private var history
    @State private var details: String?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            cards(compact: false)
            cards(compact: true)
        }
        .task(id: memoryInterval) { await sample(every: memoryInterval, threads: false) }
        .task(id: threadInterval) { await sample(every: threadInterval, threads: true) }
    }

    private var memoryInterval: Double? { scenePhase == .active ? options.memory.samplingInterval : nil }
    private var threadInterval: Double? { scenePhase == .active ? options.threads.samplingInterval : nil }

    private func sample(every interval: Double?, threads: Bool) async {
        guard let interval else { return }
        while !Task.isCancelled {
            let (sample, capturedAt) = await Task.detached(priority: .utility) {
                let sample = threads ? ProcessResourceSampler.threads() : ProcessResourceSampler.memory()
                return (sample, ContinuousClock.now)
            }.value
            guard !Task.isCancelled else { return }
            history.record(sample, sampleThreads: threads, delayed: capturedAt.duration(to: .now) > .milliseconds(500))
            try? await Task.sleep(for: .seconds(interval))
        }
    }

    private func cards(compact: Bool) -> some View {
        let width: CGFloat = compact ? 126 : 218
        let blue = options.memory.graphColor(ResourceChartDrawing.footprint)
        let purple = options.threads.graphColor(ResourceChartDrawing.threads)
        let delayed = history.threads.last?.wasDelayed == true
        return HStack(spacing: 9) {
            if options.memory.visible {
                ResourceMonitorCard(
                    title: "Memory", value: history.footprint, tint: blue, options: options.memory,
                    helpText: "App footprint \(history.footprint), compressed \(history.compressed)",
                    compact: compact, scale: 0...ResourceChartScale.memoryCeiling(history.memory),
                    detail: history.memory.last.map { $0.compressed > 0 } == true ? "↓ \(history.compressed)" : nil,
                    detailTint: ResourceChartDrawing.compressed, showDiagnostics: { details = "Memory" }
                ) {
                    MemoryResourceChart(samples: history.memory, tint: blue, lineTint: options.memory.lineColor(ResourceChartDrawing.footprint))
                }
                .frame(width: width)
                .popover(isPresented: presented("Memory"), arrowEdge: .bottom) { diagnostics }
            }
            Spacer(minLength: 0)
            if options.threads.visible {
                ResourceMonitorCard(
                    title: "Threads", value: history.count, tint: purple, options: options.threads,
                    helpText: "App threads \(history.count)" + (delayed ? ", delayed sample delivery" : ""),
                    compact: compact, scale: ResourceChartScale.threadBounds(history.threads.map(\.count)),
                    detail: delayed ? "Delay" : nil, detailTint: ResourceChartDrawing.delayed,
                    showDiagnostics: { details = "Threads" }
                ) {
                    ThreadResourceChart(samples: history.threads, tint: purple, lineTint: options.threads.lineColor(ResourceChartDrawing.threads))
                }
                .frame(width: width)
                .popover(isPresented: presented("Threads"), arrowEdge: .bottom) { diagnostics }
            }
        }
    }

    private func presented(_ title: String) -> Binding<Bool> {
        Binding(get: { details == title }, set: { details = $0 ? title : nil })
    }

    private var diagnostics: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("App resources").font(.headline)
            if options.memory.visible {
                Text("Memory footprint: \(history.footprint)")
                Text("Compressed: \(history.compressed)")
                Text("Memory every \(options.memory.interval.formatted()) s").foregroundStyle(.secondary)
            }
            if options.threads.visible {
                Text("Threads: \(history.count)")
                Text("Threads every \(options.threads.interval.formatted()) s").foregroundStyle(.secondary)
            }
        }.padding()
    }
}

// MARK: - Memory Graph Sample
struct MemoryGraphSample {
    let footprint: Double
    let compressed: Double

    var uncompressed: Double { max(footprint - compressed, 0) }
}

// MARK: - Thread graph sample
struct ThreadGraphSample {
    let count: Double
    let wasDelayed: Bool
}

// MARK: - Resource Monitor Card
struct ResourceMonitorCard<Chart: View>: View {
    let title: String
    let value: String
    let tint: Color
    let options: ResourceCardOptions
    let helpText: String
    let compact: Bool
    let scale: ClosedRange<Double>
    var detail: String? = nil
    var detailTint: Color = .secondary
    var showDiagnostics: (() -> Void)? = nil
    @ViewBuilder let chart: () -> Chart
    private var valueSize: Double { Double(options.valueSize) * (compact ? 20.0 / 26 : 1) }
    private var captionSize: Double { Double(options.captionSize) - (compact ? 1 : 0) }
    // MARK: - Body
    var body: some View {
        if let showDiagnostics {
            Button(action: showDiagnostics) {
                cardContent.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(helpText + " · Show resource details")
            .accessibilityLabel("Show resource details for \(title)")
            .accessibilityValue(value)
        } else {
            cardContent.accessibilityLabel("\(title) preview")
        }
    }

    private var cardContent: some View {
        chart()
            .frame(maxWidth: .infinity)
            .frame(height: max(compact ? 42 : 48, valueSize + captionSize + 8))
            .overlay(alignment: .leading) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .font(.system(size: captionSize, weight: .medium))
                        .foregroundStyle((RadarColorHex.color(options.caption) ?? tint).opacity(0.80))
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(value)
                            .font(.system(size: valueSize, weight: .light, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle((RadarColorHex.color(options.value) ?? Color.primary).opacity(0.66))
                        if let detail {
                            Text(detail)
                                .font(.system(size: captionSize + (compact ? 0 : 1), weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(detailTint.opacity(0.88))
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                }
                .padding(.leading, 8)
                .padding(.trailing, compact ? 5 : 28)
                .allowsHitTesting(false)
            }
            .overlay(alignment: .trailing) {
                if !compact {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(scale.upperBound, format: .number.precision(.fractionLength(0)))
                        Spacer(minLength: 0)
                        Text(scale.lowerBound, format: .number.precision(.fractionLength(0)))
                    }
                    .font(.system(size: captionSize - 2))
                    .monospacedDigit()
                    .foregroundStyle((RadarColorHex.color(options.caption) ?? Color.primary).opacity(0.60))
                    .padding(.vertical, 3)
                    .padding(.trailing, 5)
                    .allowsHitTesting(false)
                }
            }
            .modifier(ResourceChartFrameStyle())
            .padding(3)
            .background { ResourceMonitorCardSurface() }
    }
}


// MARK: - Resource Monitor Card Surface
private struct ResourceMonitorCardSurface: View {
    @AppStorage("controls.button.borderColor.v1") private var borderHex = ControlAppearance.buttonBorderColor
    @AppStorage("controls.button.borderWidth.v1") private var borderWidth = ControlAppearance.buttonBorderWidth
    @AppStorage("controls.button.cornerRadius.v1") private var cornerRadius = ControlAppearance.buttonCornerRadius
    @AppStorage("controls.button.shadowColor.v1") private var shadowHex = ControlAppearance.buttonShadowColor
    @AppStorage("controls.button.shadowRadius.v1") private var shadowRadius = ControlAppearance.buttonShadowRadius
    @AppStorage("controls.button.shadowY.v1") private var shadowY = ControlAppearance.buttonShadowY

    // MARK: - Body
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape
            .fill(
                LinearGradient(
                    colors: [Color(nsColor: .controlBackgroundColor), Color(nsColor: .windowBackgroundColor)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .shadow(color: (RadarColorHex.color(shadowHex) ?? .black).opacity(0.20), radius: shadowRadius + 1.25, y: shadowY + 0.5)
            .overlay {
                shape.strokeBorder((RadarColorHex.color(borderHex) ?? .black).opacity(0.34), lineWidth: borderWidth + 0.5)
            }
            .allowsHitTesting(false)
    }
}
// MARK: - Resource Chart Scale
struct ResourceChartScale {
    static let capacity = 24

    // MARK: - Memory Ceiling
    static func memoryCeiling(_ values: [MemoryGraphSample]) -> Double {
        let peak = values.map(\.footprint).max() ?? 0
        return max(32, ceil(peak * 1.15 / 16) * 16)
    }

    // MARK: - Thread Bounds
    static func threadBounds(_ values: [Double]) -> ClosedRange<Double> {
        let low = values.min() ?? 0
        let high = values.max() ?? 0
        return max(0, floor(low - 3))...max(6, ceil(high + 3))
    }

    // MARK: - Plot Point
    static func point(index: Int, count: Int, value: Double, bounds: ClosedRange<Double>, size: CGSize) -> CGPoint {
        let width = max(size.width - 6, 1)
        let height = max(size.height - 6, 1)
        let x = 3 + width * CGFloat(capacity - count + index) / CGFloat(capacity - 1)
        let fraction = min(max((value - bounds.lowerBound) / max(bounds.upperBound - bounds.lowerBound, 1), 0), 1)
        return CGPoint(x: x, y: 3 + height * CGFloat(1 - fraction))
    }
}

// MARK: - Resource Chart Drawing
enum ResourceChartDrawing {
    static let footprint = Color(#colorLiteral(red: 0.10, green: 0.52, blue: 0.78, alpha: 1))
    static let compressed = Color(#colorLiteral(red: 0.94, green: 0.73, blue: 0.12, alpha: 1))
    static let delayed = Color(#colorLiteral(red: 0.86, green: 0.18, blue: 0.23, alpha: 1))
    static let threads = Color(#colorLiteral(red: 0.37, green: 0.35, blue: 0.86, alpha: 1))

    // MARK: - Grid
    static func grid(_ context: GraphicsContext, size: CGSize) {
        var path = Path()
        for fraction in [CGFloat(0), 0.25, 0.5, 0.75, 1] {
            let y = 3 + (size.height - 6) * fraction
            path.move(to: CGPoint(x: 3, y: y))
            path.addLine(to: CGPoint(x: size.width - 3, y: y))
        }
        for fraction in [CGFloat(0.25), CGFloat(0.5), CGFloat(0.75)] {
            let x = 3 + (size.width - 6) * fraction
            path.move(to: CGPoint(x: x, y: 3))
            path.addLine(to: CGPoint(x: x, y: size.height - 3))
        }
        context.stroke(path, with: .color(Color.primary.opacity(0.075)), lineWidth: 0.5)
    }

    // MARK: - Line
    static func line(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for point in points.dropFirst() { path.addLine(to: point) }
        return path
    }

    // MARK: - Gradient bar
    static func bar(_ context: GraphicsContext, top: CGPoint, bottom: CGFloat, size: CGSize, color: Color, emphasized: Bool = false) {
        let width = max(1, (size.width - 6) / CGFloat(ResourceChartScale.capacity) * 0.76)
        let height = bottom - top.y
        guard height > 0 else { return }
        let rect = CGRect(x: top.x - width / 2, y: top.y, width: width, height: height)
        context.fill(Path(rect), with: .linearGradient(
            Gradient(colors: [color.opacity(emphasized ? 0.67 : 0.39), color.opacity(emphasized ? 0.26 : 0.10)]),
            startPoint: CGPoint(x: top.x, y: top.y),
            endPoint: CGPoint(x: top.x, y: bottom)
        ))
    }

    // MARK: - Current Marker
    static func marker(_ context: GraphicsContext, point: CGPoint, color: Color) {
        let circle = Path(ellipseIn: CGRect(x: point.x - 1.5, y: point.y - 1.5, width: 3, height: 3))
        context.fill(circle, with: .color(color))
        context.stroke(circle, with: .color(Color(nsColor: .windowBackgroundColor)), lineWidth: 0.75)
    }
}

// MARK: - Resource Chart Frame
struct ResourceChartFrameStyle: ViewModifier {

    // MARK: - Body
    func body(content: Content) -> some View {
        content
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 4))
            .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.13), lineWidth: 0.5) }
            .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

// MARK: - Memory Resource Chart
struct MemoryResourceChart: View {
    let samples: [MemoryGraphSample]
    let tint: Color
    let lineTint: Color

    // MARK: - Body
    var body: some View {
        Canvas { context, size in
            ResourceChartDrawing.grid(context, size: size)
            guard !samples.isEmpty else { return }
            let bounds = 0...ResourceChartScale.memoryCeiling(samples)
            let total = samples.enumerated().map { ResourceChartScale.point(index: $0.offset, count: samples.count, value: $0.element.footprint, bounds: bounds, size: size) }
            let active = samples.enumerated().map { ResourceChartScale.point(index: $0.offset, count: samples.count, value: $0.element.uncompressed, bounds: bounds, size: size) }
            for index in samples.indices {
                ResourceChartDrawing.bar(context, top: active[index], bottom: size.height - 3, size: size, color: tint)
                if samples[index].compressed > 0 {
                    ResourceChartDrawing.bar(context, top: total[index], bottom: active[index].y, size: size, color: ResourceChartDrawing.compressed, emphasized: true)
                }
            }
            context.stroke(ResourceChartDrawing.line(total), with: .color(lineTint), style: StrokeStyle(lineWidth: 0.95, lineCap: .round, lineJoin: .round))
            if let last = total.last { ResourceChartDrawing.marker(context, point: last, color: lineTint) }
        }
    }
}

// MARK: - Thread Resource Chart
struct ThreadResourceChart: View {
    let samples: [ThreadGraphSample]
    let tint: Color
    let lineTint: Color

    // MARK: - Body
    var body: some View {
        Canvas { context, size in
            ResourceChartDrawing.grid(context, size: size)
            let bounds = ResourceChartScale.threadBounds(samples.map(\.count))
            let points = samples.enumerated().map {
                ResourceChartScale.point(index: $0.offset, count: samples.count, value: $0.element.count, bounds: bounds, size: size)
            }
            for (sample, point) in zip(samples, points) {
                let color = sample.wasDelayed ? ResourceChartDrawing.delayed : tint
                ResourceChartDrawing.bar(context, top: point, bottom: size.height - 3, size: size, color: color, emphasized: sample.wasDelayed)
                if sample.wasDelayed { ResourceChartDrawing.marker(context, point: point, color: color) }
            }
            context.stroke(ResourceChartDrawing.line(points), with: .color(lineTint), style: StrokeStyle(lineWidth: 0.95, lineCap: .round, lineJoin: .round))
            if let last = points.last {
                let color = samples.last?.wasDelayed == true ? ResourceChartDrawing.delayed : lineTint
                ResourceChartDrawing.marker(context, point: last, color: color)
            }
        }
    }
}
#endif
