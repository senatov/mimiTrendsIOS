import SwiftUI

struct RadarDailyChangesView: View {
    @Environment(RadarTableColorStore.self) private var colors
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("provider.configurationRevision.v1") private var configurationRevision = 0
    @AppStorage("provider.healthRevision.v1") private var healthRevision = 0
    @State private var closes: [Double] = []
    @State private var loadedReference: RadarDailyChangeReference?
    let signal: ScanResult

    private var hasCurrentPrice: Bool {
        signal.currentPriceSource == "Yahoo candle" && signal.currentPriceAtMillis != nil && signal.currentPrice != nil
    }

    private var reference: RadarDailyChangeReference {
        let time = (hasCurrentPrice ? signal.currentPriceAtMillis : nil) ?? signal.signalEpochMillis
        return RadarDailyChangeReference(symbol: signal.symbol,
            priceTime: Date(timeIntervalSince1970: Double(time) / 1_000))
    }

    private var providerAvailable: Bool {
        _ = configurationRevision
        _ = healthRevision
        return MarketProviderAccess.isOperational(.yahoo)
    }

    var body: some View {
        let reference = reference
        let enabled = providerAvailable
        let price = (hasCurrentPrice ? signal.currentPrice : nil) ?? signal.price
        let baselines = enabled && loadedReference == reference ? closes : []
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { values(price: price, baselines: baselines) }
                .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 2) { values(price: price, baselines: baselines) }
        }
        .font(.caption.monospacedDigit())
        .help("Yahoo price changes against the close 1, 5 and 21 trading sessions ago.")
        .task(id: enabled ? reference : nil) {
            guard enabled else { return }
            while !Task.isCancelled {
                let bars = await RadarDailyBarCache.shared.bars(for: reference)
                guard !Task.isCancelled else { return }
                closes = reference.previousCloses(from: bars)
                loadedReference = reference
                if !bars.isEmpty { return }
                try? await Task.sleep(for: .seconds(300))
            }
        }
    }

    private func values(price: Double, baselines: [Double]) -> some View {
        ForEach(RadarChangePeriod.allCases, id: \.self) { period in
            let change = RadarDailyChangeReference.change(period, price: price, previousCloses: baselines)
            let formatted = change.map {
                "\($0.formatted(.number.sign(strategy: .always(includingZero: false)).precision(.fractionLength(2))))%"
            }
            HStack(spacing: 3) {
                Text(period.rawValue)
                    .foregroundStyle(.secondary)
                Text(formatted ?? "—")
                    .foregroundStyle(changeColor(change))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(period.accessibilityTitle)
            .accessibilityValue(formatted ?? "Unavailable")
        }
    }

    private func changeColor(_ change: Double?) -> Color {
        guard let change, change != 0 else { return .secondary }
        return colors.color(change < 0 ? .fall : .rise, dark: colorScheme == .dark)
    }
}
