import SwiftUI

struct RadarChartHeader: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(RadarTableColorStore.self) private var palette: RadarTableColorStore?
    private var ink: RadarTextPalette { RadarTextPalette(dark: scheme == .dark, colors: palette) }

    let symbol: String
    let companyName: String
    let metadata: RadarCompanyMetadata?
    let signal: ScanResult?
    let eventBar: MinuteBar?
    let lastBar: MinuteBar?
    let provider: String
    let rates: DisplayCurrencyRates?
    let currency: String
    let hasTrades: Bool
    let focusAvailable: Bool
    @Binding var showingTrades: Bool
    @Binding var showingSignalFocus: Bool
    @Binding var range: RadarChartRange

    @State private var showingEvent = false

    private var displayTurnover: Double? {
        guard let signal, let turnover = signal.recentTurnover else { return nil }
        let source = signal.priceCurrency ?? MinuteBar.defaultCurrency(for: signal.symbol)
        return source == currency ? turnover : rates?.convert(turnover, from: source, to: currency)
    }

    var body: some View {
        #if os(iOS)
        RadarControlStrip {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    instrumentSummary
                    eventDetailsButton
                    Spacer(minLength: 0)
                }
                HStack(spacing: 10) {
                    chartControls
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        #else
        RadarControlStrip {
            instrumentSummary
            eventDetailsButton
            Spacer(minLength: 0)
            chartControls
        }
        #endif
    }

    @ViewBuilder
    private var eventDetailsButton: some View {
        if let event = eventBar {
            Button { showingEvent = true } label: {
                Image(systemName: "info.circle").frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Event candle details")
            .popover(isPresented: $showingEvent) {
                VStack(alignment: .leading, spacing: 4) {
                    let volume = event.volumeStatus == .missing ? "unavailable" : Int(event.volume).formatted()
                    let direction = event.close > event.open ? "↑" : event.close < event.open ? "↓" : "→"
                    let time = Date(timeIntervalSince1970: TimeInterval(event.minuteEpochSeconds))
                        .formatted(date: .abbreviated, time: .shortened)
                    Text("Event candle \(time) \(direction) · O \(event.open.formatted(.number.precision(.fractionLength(2)))) · H \(event.high.formatted(.number.precision(.fractionLength(2)))) · L \(event.low.formatted(.number.precision(.fractionLength(2)))) · C \(event.close.formatted(.number.precision(.fractionLength(2)))) · Volume \(volume)")
                        .font(.body.monospacedDigit())
                        .foregroundStyle(ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("Event candle \(time), \(direction == "↑" ? "up" : direction == "↓" ? "down" : "flat"). Open \(event.open), high \(event.high), low \(event.low), close \(event.close), volume \(volume)")
                    if let turnover = displayTurnover {
                        Text("30-minute turnover \(turnover.formatted(.currency(code: currency)))")
                            .font(.body.monospacedDigit())
                            .foregroundStyle(ink.secondary)
                    }
                }
                .padding()
                .lineLimit(nil)
                .frame(width: 320)
            }
        }
    }

    private var instrumentSummary: some View {
        HStack(spacing: 10) {
            identity.fixedSize()
            quote
                .layoutPriority(1)
        }
        .lineLimit(1)
        .radarArrival(symbol)
    }

    private var chartControls: some View {
        HStack(spacing: 12) {
            if hasTrades {
                TrendsActionButton(title: "Trades", systemImage: "point.topleft.down.curvedto.point.bottomright.up",
                                   glass: true,
                                   tint: showingTrades ? .orange : .blue) { showingTrades.toggle() }
                    .accessibilityLabel("Show imported trades on the chart")
                    .accessibilityValue(showingTrades ? "On" : "Off")
            }
            RadarFocusButton(showingFocus: $showingSignalFocus, available: focusAvailable)
                .padding(.trailing, 12)
            Text("Range:").font(.body).foregroundStyle(ink.secondary)
            Menu {
                ForEach(RadarChartRange.allCases) { option in
                    Button {
                        range = option
                    } label: {
                        if range == option {
                            Label(option.title, systemImage: "checkmark")
                        } else {
                            Text(option.title)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(range.title).monospacedDigit()
                    Image(systemName: "chevron.down")
                        .font(.body.weight(.regular))
                }
                .font(.body)
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .frame(minWidth: 92, minHeight: GlassControlSize.height)
                .glassEffect(.regular.interactive(), in: Capsule())
                .glassBackdropShadow()
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Chart period")
            .accessibilityValue(range.title)
        }
        .lineLimit(1)
    }

    private var identity: some View {
        HStack(spacing: 10) {
            if !symbol.isEmpty {
                RadarCompanyMark(metadata: metadata, name: companyName, size: 25, showsPlaceholder: true)
            }
            HStack(alignment: .center, spacing: 8) {
                if let flag = RadarCompanyMetadata.flag(for: RadarCompanyMetadata.listingCountry(for: symbol)) {
                    Text(flag).accessibilityLabel("Listing country")
                }
                Text(symbol.isEmpty ? "No symbol selected" : symbol)
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(ink.blue)
                    .help(companyName)
                Text(currency).font(.body).foregroundStyle(ink.secondary)
            }
        }
    }

    @ViewBuilder
    private var quote: some View {
        if let signal {
            let price = RadarSignalPrice.display(signal, rates: rates, currency: currency)
            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(price.text).font(.title3.weight(.regular).monospacedDigit())
                        .foregroundStyle(ink.price).help(price.explanation)
                    Text(signal.windowChangePercent.formatted(.number.sign(strategy: .always()).precision(.fractionLength(2))) + "%")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(signal.windowChangePercent < 0 ? ink.fall : ink.rise)
                }
                Text(RadarSignalPresentation.title(for: signal.signalSource))
                    .font(.body).foregroundStyle(ink.blue)
                status(signal.currentPrice == nil ? "Event price" : "Latest \(signal.currentPriceSource ?? "price")",
                       epoch: (signal.currentPriceAtMillis ?? signal.signalEpochMillis) / 1_000)
            }
        } else if let lastBar {
            HStack(alignment: .center, spacing: 8) {
                Text(lastBar.close, format: .currency(code: currency).precision(.fractionLength(2)))
                    .font(.title3.weight(.regular).monospacedDigit())
                    .foregroundStyle(ink.price)
                status("\(provider) close", epoch: lastBar.minuteEpochSeconds)
            }
        }
    }

    private func status(_ title: String, epoch: Int64) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.body.weight(.regular))
                .foregroundStyle(ink.purple)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(.purple.opacity(0.09), in: Capsule())
            Text(RadarChartTimestamp.string(Date(timeIntervalSince1970: Double(epoch))))
                .font(.body.monospacedDigit()).foregroundStyle(ink.secondary)
        }
    }
}

struct RadarControlStrip<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row
            ScrollView(.horizontal) { row.fixedSize() }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var row: some View {
        HStack(spacing: 10) { content }
            .lineLimit(1)
            .padding(.vertical, 4)
    }
}

enum RadarChartTimestamp {
    static var labelFont: Font {
        #if os(macOS)
        .title3.monospacedDigit()
        #else
        .body.monospacedDigit()
        #endif
    }

    static func string(_ date: Date) -> String {
        date.formatted(.verbatim(
            "\(day: .twoDigits).\(month: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
            locale: Locale(identifier: "en_US_POSIX"), timeZone: .current, calendar: Calendar(identifier: .gregorian)
        ))
    }
}

struct RadarFocusButton: View {
    @Binding var showingFocus: Bool
    let available: Bool

    private var showHistory: Bool { !available || showingFocus }

    var body: some View {
        TrendsActionButton(title: showHistory ? "Full history" : "Signal focus",
                           systemImage: showHistory ? "chart.xyaxis.line" : "scope",
                           glass: true, tint: .blue) {
            showingFocus.toggle()
        }
        .fixedSize()
        .disabled(!available)
        .help(available ? (showingFocus ? "Show the entire selected period" : "Zoom in on the signal")
                        : "No separate signal interval is available for this period.")
    }
}
