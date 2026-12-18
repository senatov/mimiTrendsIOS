import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct RadarSignalRow: View {
    @Environment(RadarTableColorStore.self) private var tableColors
    @Environment(RadarTableTypographyStore.self) private var tableTypography
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("controls.button.iconColor.v1") private var actionIconColor = ""
    let signal: ScanResult
    let companyName: String
    let companyMetadata: RadarCompanyMetadata?
    let insiderPurchases: [EDGARInsiderFiling]
    let instrumentISIN: String?
    let midpoint: RadarMidpoint?
    let currencyRates: DisplayCurrencyRates?
    let displayCurrency: String
    let compact: Bool
    let isSelected: Bool
    let widths: RadarSignalColumnWidths
    let onHide: (ScanResult) -> Void
    let onSelect: () -> Void
    let onShowCoverage: (RadarCoverageRequest) -> Void

    var body: some View {
        Group {
            if compact {
                compactContent
            } else {
                wideContent
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(backgroundColor)
        .overlay {
            if !compact {
                RadarSignalColumnLines(widths: widths, color: tableColor(.signalGrid), horizontalInset: 8)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(companyName), \(signal.symbol)")
        .accessibilityHint(isWatch ? "Unconfirmed watch candidate. Open stock chart." : "Open stock chart")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default) { onSelect() }
        .radarChartMenu(symbol: signal.symbol, isin: instrumentISIN) {
            ControlGroup {
                Button(isSelected ? "Refresh Radar Chart" : "Show in Radar Chart",
                       systemImage: isSelected ? "arrow.clockwise" : "chart.xyaxis.line", action: onSelect)
                Button("Copy Ticker", systemImage: "number") { copy(signal.symbol) }
                Button("Copy Search Keyword", systemImage: "doc.on.doc") {
                    copy(RadarSearchKeyword.from(companyName: companyName, symbol: signal.symbol))
                }
                if let instrumentISIN {
                    Button("Copy ISIN", systemImage: "barcode") { copy(instrumentISIN) }
                }
            }
            .controlGroupStyle(.compactMenu)
            if let filing = insiderPurchases.first {
                Divider()
                Link("Open SEC Filing", destination: filing.documentURL)
                Button("Remove from Radar", systemImage: "eye.slash", role: .destructive) { onHide(signal) }
            }
            Divider()
            Text(eventTiming)
        }
    }

    private var compactContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                companyIdentity
                    .layoutPriority(1)
                Spacer()
                priceCell
            }
            HStack(spacing: 8) {
                eventBadge
                if signal.dataStatus != "MIDPOINT_JUMP" && !signal.isDisclosure && !signal.symbol.hasPrefix("LS:") { eventSparkline }
                Spacer(minLength: 4)
                movement
                windowText
            }
            dailyChanges
            RadarInsiderPurchaseBadge(filings: insiderPurchases)
            ageText
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
    }

    private var wideContent: some View {
        HStack(spacing: 0) {
            companyIdentity
            .padding(.horizontal, 6)
            .frame(width: widths.company, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: onSelect)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    eventBadge
                        .onTapGesture(perform: onSelect)
                    Spacer(minLength: 4)
                    if signal.dataStatus != "MIDPOINT_JUMP" && !signal.isDisclosure && !signal.symbol.hasPrefix("LS:") { eventSparkline.onTapGesture(perform: onSelect) }
                    Button {
                        onShowCoverage(RadarCoverageRequest(symbol: signal.symbol, companyName: companyName))
                    } label: {
                        Image(systemName: "ear")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(RadarColorHex.color(actionIconColor) ?? tableColor(.signalActionAccent))
                    }
                    .buttonStyle(TrendsActionButtonStyle(tint: tableColor(.signalActionAccent), compact: true, tiny: true))
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityLabel("Rumors for \(signal.symbol)")
                    .accessibilityHint("Show news for this stock")
                    .help("Rumors for \(signal.symbol)")
                }
                dailyChanges
                RadarInsiderPurchaseBadge(filings: insiderPurchases)
            }
            .padding(.leading, 6)
            .padding(.trailing, 16)
            .frame(width: widths.event)
            .background(isWatch ? Color.blue.opacity(colorScheme == .dark ? 0.22 : 0.11) : .clear)
            movement
                .padding(.horizontal, 6)
                .frame(width: widths.movement, alignment: .trailing)
                .contentShape(Rectangle())
                .onTapGesture(perform: onSelect)
            windowText
                .padding(.horizontal, 6)
                .frame(width: widths.window, alignment: .trailing)
                .contentShape(Rectangle())
                .onTapGesture(perform: onSelect)
            priceCell
                .padding(.horizontal, 6)
                .frame(width: widths.price, alignment: .trailing)
                .contentShape(Rectangle())
                .onTapGesture(perform: onSelect)
            ageText
                .padding(.horizontal, 6)
                .frame(width: widths.age, alignment: .trailing)
                .contentShape(Rectangle())
                .onTapGesture(perform: onSelect)
        }
        .font(tableTypography.font(size: tableTypography.size))
    }

    @ViewBuilder private var dailyChanges: some View {
        if !isWatch && MarketCandidateFilter.supportsYahooBars(symbol: signal.symbol) {
            RadarDailyChangesView(signal: signal)
        }
    }

    private var companyIdentity: some View {
        HStack(spacing: 5) {
            RadarCompanyMark(metadata: companyMetadata, name: companyName, showsPlaceholder: true)
            Text(companyName).font(.body).lineLimit(1)
            if let flag = RadarCompanyMetadata.flag(for: RadarCompanyMetadata.listingCountry(for: signal.symbol)) {
                Text(flag).accessibilityLabel("Listing country")
            }
        }
    }

    private var eventBadge: some View {
        Text(eventLabel)
            .font(tableTypography.font(size: max(10, tableTypography.size - 1)))
            .foregroundStyle(eventColor)
            .lineLimit(1)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(isWatch ? Color.blue.opacity(0.14) : eventColor.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 6))
            .help(isWatch ? "Recent price movement for observation only. Confirmation criteria were not met." : eventExplanation)
    }

    private var eventSparkline: some View {
        let minutes = Int64(signal.signalWindowLabel.prefix(while: \.isNumber)) ?? 0
        return RadarSignalSparkline(symbol: signal.symbol, eventMillis: signal.signalEpochMillis,
                                    windowStart: signal.anchorCandle?.minuteEpochSeconds ??
                                        signal.signalEpochMillis / 1_000 - minutes * 60,
                                    falling: signal.windowChangePercent < 0)
    }

    private var movement: some View {
        Text(signal.isDisclosure ? "—" : "\(signal.windowChangePercent.formatted(.number.sign(strategy: .always()).precision(.fractionLength(2))))%")
            .font(tableTypography.font(size: tableTypography.size * 0.86).monospacedDigit())
            .foregroundStyle(signal.windowChangePercent < 0 ? tableColor(.fall) : tableColor(.rise))
            .lineLimit(1)
            .help(signal.isDisclosure ? "No candle movement for a filing." : "Change over the \(signal.signalWindowLabel) event window, ending \(eventDate.formatted(date: .abbreviated, time: .shortened)).")
    }

    private var windowText: some View {
        Text(signal.signalWindowLabel)
            .font(tableTypography.font(size: tableTypography.size * 0.86).monospacedDigit())
            .foregroundStyle(tableColor(.signalMutedText))
            .lineLimit(1)
    }

    private var isRapidDrop: Bool { signal.signalSource == StatisticalCandleDetector.down || signal.signalSource.lowercased() == "rapid crash" }

    private var isBouncing: Bool {
        RadarSignalPresentation.isDropBouncing(signal)
    }

    private var eventLabel: String {
        if signal.isDisclosure { return insiderPurchases.first?.openInsiderCompany == nil ? "SEC" : "OpenInsider" }
        let label = RadarSignalPresentation.badge(for: signal)
        return signal.isRetained ? "\(label) · RECENT" : label
    }

    private var eventExplanation: String {
        if signal.dataStatus == "MIDPOINT_JUMP" { return "Unusual change in the same venue’s bid/ask midpoint." }
        if signal.isDisclosure { return "Form 4 purchase. Price is the reported trade price." }
        if signal.signalSource == MultiHourRiseDetector.source {
            let anchor = signal.signalPrice.formatted(.number.precision(.fractionLength(2)))
            let close = signal.price.formatted(.number.precision(.fractionLength(2)))
            let recent = signal.recentTurnover.map {
                " Last 30-minute turnover: \($0.formatted(.currency(code: signal.priceCurrency ?? "USD")))."
            } ?? ""
            return "Rise over \(signal.signalWindowLabel): \(signal.windowChangePercent.formatted(.number.precision(.fractionLength(2))))%. Anchor close: \(anchor); event close: \(close).\(recent) High volatility; check current liquidity."
        }
        guard let candle = signal.eventCandle else {
            return "\(eventLabel). Original candle details were not saved for this older signal."
        }
        let direction = candle.close > candle.open ? "up" : candle.close < candle.open ? "down" : "flat"
        let time = Date(timeIntervalSince1970: TimeInterval(candle.minuteEpochSeconds))
            .formatted(date: .abbreviated, time: .shortened)
        let anchor = signal.anchorCandle.map {
            " Anchor close \($0.close.formatted(.number.precision(.fractionLength(2))))."
        } ?? ""
        let turnover = signal.recentTurnover.map {
            " 30-minute turnover \($0.formatted(.currency(code: signal.priceCurrency ?? "USD")))."
        } ?? ""
        return "\(eventLabel) · \(time) · \(direction) candle. Open \(candle.open), high \(candle.high), low \(candle.low), close \(candle.close), volume \(Int(candle.volume)).\(anchor)\(turnover)"
    }

    private var eventColor: Color {
        if signal.isDisclosure || isBouncing || isWatch { return tableColor(.signalBodyText) }
        if signal.signalSource.lowercased() == "tradable corridor" { return tableColor(.signalActionAccent) }
        return signal.windowChangePercent < 0 ? tableColor(.fall) : tableColor(.rise)
    }

    private var isWatch: Bool { RadarWatchCandidates.isWatch(signal) }

    private var backgroundColor: Color {
        if isRapidDrop && !isBouncing { return tableColor(.criticalRow) }
        return isSelected ? tableColor(.selectedRow) : tableColor(.signalRowFill)
    }

    private var eventDate: Date {
        Date(timeIntervalSince1970: TimeInterval(signal.signalEpochMillis) / 1_000)
    }

    @ViewBuilder private var ageText: some View {
        if signal.isSavedWatch == true {
            Text(eventDate.formatted(.dateTime.day().month(.twoDigits).hour().minute()))
                .font(.caption.monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.65)
                .help("Saved observation from \(eventDate.formatted()). No current confirmation.")
        } else {
            liveAge
        }
    }

    private var liveAge: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let seconds = max(0, Int(context.date.timeIntervalSince(eventDate)))
            Text(String(format: "%02d:%02d", seconds / 60, seconds % 60))
                .accessibilityLabel("Event age")
                .accessibilityValue("\(seconds / 60) minutes, \(seconds % 60) seconds")
                .help(eventTiming)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .font(tableTypography.font(size: tableTypography.size * 0.86).monospacedDigit())
                .foregroundStyle(tableColor(.signalMutedText))
        }
    }

    private var eventTiming: String {
        let eventTime = eventDate.formatted(date: .abbreviated, time: .standard)
        guard signal.scanEvaluatedAtMillis > signal.signalEpochMillis else { return "Event \(eventTime)" }
        let evaluationDate = Date(timeIntervalSince1970: Double(signal.scanEvaluatedAtMillis) / 1_000)
        let evaluationTime = evaluationDate.formatted(date: .abbreviated, time: .standard)
        return "Event \(eventTime) · Evaluated \(evaluationTime)"
    }

    private var priceCell: some View {
        RadarPriceCell(signal: signal, midpoint: midpoint, rates: currencyRates, currency: displayCurrency)
    }

    private func tableColor(_ role: RadarTableColorRole) -> Color {
        tableColors.color(role, dark: colorScheme == .dark)
    }

    private func copy(_ value: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        #else
        UIPasteboard.general.string = value
        #endif
    }
}

enum RadarSearchKeyword {
    static func from(companyName: String, symbol: String) -> String {
        displayName(companyName, symbol: symbol) ??
            String(symbol.prefix(while: { $0 != "." })).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func displayName(_ companyName: String, symbol: String) -> String? {
        let source = companyName
            .replacingOccurrences(
                of: #"(?i)\s+DL\s*[-.,]*\s*\d+(?:[.,]\d+)?\s*$"#,
                with: "", options: .regularExpression
            )
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty,
              source.caseInsensitiveCompare(symbol.trimmingCharacters(in: .whitespacesAndNewlines)) != .orderedSame else {
            return nil
        }

        var words = source
            .replacingOccurrences(of: "[,.;:()\\[\\]]+", with: " ", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
            .filter { $0.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains) }
            .filter { $0.caseInsensitiveCompare("com") != .orderedSame }

        while words.first?.caseInsensitiveCompare("The") == .orderedSame { words.removeFirst() }
        while words.last?.caseInsensitiveCompare("The") == .orderedSame { words.removeLast() }
        while let last = words.last, isRemovableSuffix(last) || last == "&" { words.removeLast() }

        // Long hyphenated legal names often contain several administrative words
        // that make a poor web search. The first name is a useful keyword here.
        if words.contains(where: { $0.contains("-") && $0.count >= 16 }), let first = words.first {
            return first
        }

        let cleaned = words.prefix(2).joined(separator: " ")
        guard !cleaned.isEmpty else { return nil }
        if cleaned.contains(where: \.isLowercase) { return cleaned }

        return words.prefix(2).map { word in
            let letters = word.filter(\.isLetter)
            guard letters.count > 3 else { return word }
            let lowercased = word.lowercased()
            return lowercased.prefix(1).uppercased() + lowercased.dropFirst()
        }.joined(separator: " ")
    }

    static func cleanedCompanyName(_ companyName: String, symbol: String) -> String {
        displayName(companyName, symbol: symbol) ?? companyName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isRemovableSuffix(_ word: String) -> Bool {
        let normalized = word.filter { $0.isLetter || $0.isNumber }.uppercased()
        return legalSuffixes.contains(normalized) ||
            normalized.range(of: "^[A-Z0-9]$", options: .regularExpression) != nil ||
            normalized.range(of: "^(ACT|ACTION|ORD|ORDINARY)[A-Z0-9]?$", options: .regularExpression) != nil
    }

    private static let legalSuffixes: Set<String> = [
        "AG", "SE", "INC", "INCORPORATED", "CORP", "CORPORATION", "PLC", "LTD", "LIMITED",
        "SA", "SAS", "SPA", "NV", "BV", "GMBH", "KG", "KGAA", "CO", "COMPANY"
    ]
}

struct RadarSignalColumnLines: View {
    let widths: RadarSignalColumnWidths
    let color: Color
    let horizontalInset: CGFloat

    var body: some View {
        GeometryReader { geometry in
            Path { path in
                var x = horizontalInset + widths.company
                for width in [widths.event, widths.movement, widths.window, widths.price] {
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: geometry.size.height))
                    x += width
                }
            }
            .stroke(color, lineWidth: 1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
