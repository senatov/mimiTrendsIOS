import SwiftUI
#if os(macOS)
import AppKit
#endif

struct RadarSignalList: View {
    @Environment(\.pixelLength) private var pixel
    @Environment(RadarTableColorStore.self) private var tableColors
    @Environment(RadarTableTypographyStore.self) private var tableTypography
    @Environment(\.colorScheme) private var colorScheme
    @Binding var symbol: String
    let signals: [ScanResult]
    let activity: RadarActivity?
    let companyNames: [String: String]
    let companyMetadata: [String: RadarCompanyMetadata]
    let insiderTrades: [String: [InsiderTrade]]
    let insiderFilterMessage: String?
    let instrumentISINs: [String: String]
    let midpoints: [String: RadarMidpoint]
    let currencyRates: DisplayCurrencyRates?
    let displayCurrency: String
    let selected: ScanResult?
    let compact: Bool
    let panelWidth: CGFloat
    let errorMessage: String?
    let isHistoryLoading: Bool
    let emptyStateMessage: String
    let onHide: (ScanResult) -> Void
    let onSelect: (ScanResult) -> Void
    @AppStorage("radar.sort.column.v1") private var storedSortColumn = RadarSortColumn.age.rawValue
    @AppStorage("radar.sort.ascending.v1") private var ascending = true
    @State private var columnWidthOverrides: [RadarSortColumn: CGFloat] = [:]
    @FocusState private var listFocused: Bool
    @FocusState private var searchFocused: Bool
    @State private var coverageRequest: RadarCoverageRequest?
    private var sortColumn: RadarSortColumn {
        get { RadarSortColumn(rawValue: storedSortColumn) ?? .age }
    }
    private var scrollbarGutter: CGFloat {
        #if os(macOS)
        CGFloat(NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy))
        #else
        0
        #endif
    }
    private var watchCount: Int { signals.filter(RadarWatchCandidates.isWatch).count }
    private var disclosureCount: Int { signals.filter(\.isDisclosure).count }
    private var germanCount: Int {
        signals.filter { RadarCompanyMetadata.listingCountry(for: $0.symbol) == "DE" }.count
    }

    private func midpoint(_ row: ScanResult) -> RadarMidpoint? {
        (row.instrumentISIN ?? instrumentISINs[row.symbol]).flatMap { midpoints[$0] }
    }

    private func displayedPrice(_ row: ScanResult) -> Double? {
        if let quote = midpoint(row), quote.usable(at: Date(), after: row.currentPriceAtMillis ?? row.signalEpochMillis),
           let value = quote.converted(rates: currencyRates, currency: displayCurrency) { return value }
        return RadarSignalPrice.display(row, rates: currencyRates, currency: displayCurrency).convertedAmount
    }

    private var sortedSignals: [ScanResult] {
        signals.sorted { left, right in
            if RadarWatchCandidates.isWatch(left) != RadarWatchCandidates.isWatch(right) {
                return !RadarWatchCandidates.isWatch(left)
            }
            let comparison: ComparisonResult
            switch sortColumn {
            case .company:
                comparison = companyDisplayName(for: left.symbol)
                    .localizedStandardCompare(companyDisplayName(for: right.symbol))
            case .event:
                comparison = left.signalSource.localizedStandardCompare(right.signalSource)
            case .movement:
                comparison = left.windowChangePercent == right.windowChangePercent ? .orderedSame
                    : left.windowChangePercent < right.windowChangePercent ? .orderedAscending : .orderedDescending
            case .window:
                let lhs = Int(left.signalWindowLabel.prefix { $0.isNumber }) ?? 0
                let rhs = Int(right.signalWindowLabel.prefix { $0.isNumber }) ?? 0
                comparison = lhs == rhs ? .orderedSame : lhs < rhs ? .orderedAscending : .orderedDescending
            case .price:
                let lhs = displayedPrice(left)
                let rhs = displayedPrice(right)
                comparison = lhs == rhs ? .orderedSame
                    : (lhs ?? -.infinity) < (rhs ?? -.infinity) ? .orderedAscending : .orderedDescending
            case .age:
                // A smaller age means a newer signal, so compare timestamps in reverse.
                comparison = left.signalEpochMillis == right.signalEpochMillis ? .orderedSame
                    : left.signalEpochMillis > right.signalEpochMillis ? .orderedAscending : .orderedDescending
            }
            if comparison == .orderedSame { return left.symbol < right.symbol }
            return ascending ? comparison == .orderedAscending : comparison == .orderedDescending
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    radarHeading
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    symbolSearch
                        .frame(width: 200)
                }
                VStack(alignment: .trailing, spacing: 6) {
                    ViewThatFits(in: .horizontal) {
                        radarHeading
                            .fixedSize(horizontal: true, vertical: false)
                        radarTitle
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    symbolSearch
                        .frame(maxWidth: 200)
                }
            }
            tableSeparator
            Text("WATCH rows are unconfirmed. SAVED shows an earlier observation. Y delayed indicates delayed candles.")
                .font(.footnote)
                .foregroundStyle(tableColor(.signalMutedText))
                .lineLimit(1)
            if let insiderFilterMessage {
                Text(insiderFilterMessage)
                    .font(.footnote)
                    .foregroundStyle(tableColor(.signalMutedText))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let errorMessage {
                Text(errorMessage).font(.footnote).foregroundStyle(tableColor(.fall))
            }
            if isHistoryLoading && signals.isEmpty {
                RadarWarmupOverlay()
            } else if signals.isEmpty {
                VStack {
                    Spacer(minLength: 16)
                    if let activity {
                        RadarActivityBanner(activity: activity)
                            .frame(maxWidth: 440)
                    }
                    Text("Waiting for price movements")
                        .font(.title2.weight(.light))
                        .foregroundStyle(TrendsColors.ink)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                    Text(emptyStateMessage)
                        .font(.callout)
                        .foregroundStyle(tableColor(.signalMutedText))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 520)
                    Spacer(minLength: 16)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                if !compact {
                    header
                }
                GeometryReader { _ in
                    let contentWidth = max(0, panelWidth - 22 - (compact ? 0 : scrollbarGutter))
                    let widths = fittedWidths(availableWidth: contentWidth - 16)
                    let items = sortedSignals.map(RadarSignalItem.init)
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(items.enumerated(), id: \.element.id) { index, item in
                                    RadarSignalRow(
                                        signal: item.signal,
                                        companyName: companyDisplayName(for: item.signal.symbol),
                                        companyMetadata: companyMetadata[item.signal.symbol],
                                        insiderTrades: insiderTrades[item.signal.symbol] ?? [],
                                        instrumentISIN: item.signal.instrumentISIN ?? instrumentISINs[item.signal.symbol],
                                        midpoint: midpoint(item.signal),
                                        currencyRates: currencyRates,
                                        displayCurrency: displayCurrency,
                                        compact: compact,
                                        isSelected: isSelected(item.signal),
                                        alternate: !index.isMultiple(of: 2),
                                        widths: widths,
                                        onHide: onHide,
                                        onSelect: {
                                            listFocused = true
                                            onSelect(item.signal)
                                        },
                                        onShowCoverage: { coverageRequest = $0 }
                                    )
                                    .id(item.id)
                                    .accessibilityAddTraits(isSelected(item.signal) ? [.isSelected] : [])
                                    tableSeparator
                                }
                            }
                        }
                        .focusable()
                        .focusEffectDisabled()
                        .focused($listFocused)
                        .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { key in
                            guard key.modifiers.intersection([.command, .control, .option, .shift]).isEmpty,
                                  !searchFocused else { return .ignored }
                            let down = key.key == .downArrow
                            let current = items.firstIndex { isSelected($0.signal) }
                            let index = current.map { $0 + (down ? 1 : -1) } ?? (down ? 0 : items.count - 1)
                            guard items.indices.contains(index) else { return .handled }
                            let item = items[index]
                            onSelect(item.signal)
                            proxy.scrollTo(item.id)
                            return .handled
                        }
                    }
                    .frame(width: contentWidth + (compact ? 0 : scrollbarGutter), alignment: .leading)
                }
            }
        }
        .frame(width: max(0, panelWidth - 22), alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(tableColor(.signalBodyText))
        .background(tableColor(.signalTableFill), in: RoundedRectangle(cornerRadius: 10))
        .trendsPanel()
        .sheet(item: $coverageRequest) { request in
            RadarCoverageView(request: request)
                .frame(minWidth: 360, minHeight: 260)
        }
    }

    private var header: some View {
        let widths = fittedWidths(availableWidth: max(0, panelWidth - 22 - scrollbarGutter - 16))
        return HStack(spacing: 0) {
            ForEach(RadarSortColumn.allCases, id: \.self) { column in
                headerCell(column, width: widths.width(for: column))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(tableTypography.signalFont)
        .foregroundStyle(tableColor(.signalHeaderText))
        .padding(.leading, 8)
        .padding(.trailing, 8 + scrollbarGutter)
        .padding(.vertical, 3)
        .background(tableColor(.signalHeaderFill))
        .overlay {
            RadarSignalColumnLines(widths: widths, color: tableColor(.signalGrid), horizontalInset: 8)
                .padding(.trailing, scrollbarGutter)
        }
        .overlay(alignment: .bottom) { tableSeparator }
    }

    private var radarTitle: some View {
        Label("MARKET RADAR", systemImage: "dot.radiowaves.left.and.right")
            .font(.system(.body, design: .default).weight(.regular))
            .tracking(0.7)
            .foregroundStyle(tableColor(.signalHeaderText))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background {
                Capsule()
                    .fill(.clear)
                    .glassEffect(.regular.tint(tableColor(.signalHeaderFill)), in: Capsule())
                    .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
            }
    }

    private var radarHeading: some View {
        HStack(spacing: 10) {
            radarTitle
            Text("\(signals.count - watchCount - disclosureCount) SIGNALS · \(watchCount) WATCH")
                .font(.system(.footnote, design: .default).weight(.regular))
                .foregroundStyle(tableColor(.signalMutedText))
            if !insiderTrades.isEmpty {
                Text("· Insiders \(insiderTrades.count)").font(.footnote.monospacedDigit())
            }
            Text("· DE \(germanCount)")
                .font(.system(.footnote, design: .default).weight(.regular))
                .foregroundStyle(tableColor(.signalMutedText))
            Text(displayCurrency)
                .font(.system(.footnote, design: .default).weight(.regular))
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(tableColor(.signalHeaderFill), in: RoundedRectangle(cornerRadius: 5))
                .help(currencyRates.map { "ECB reference rates dated \($0.date)" } ?? "Waiting for ECB exchange rates")
        }
    }

    private var symbolSearch: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Ticker symbol", text: $symbol)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .autocorrectionDisabled()
                .accessibilityLabel("Radar symbol")
                .accessibilityIdentifier("radarSymbolField")
        }
        .font(.callout)
        .padding(.horizontal, 10)
        #if os(iOS)
        .frame(minHeight: 44)
        #else
        .frame(minHeight: 28)
        #endif
        .background(.quaternary, in: Capsule())
        .overlay {
            Capsule().strokeBorder(searchFocused ? Color.accentColor : Color.clear, lineWidth: 2)
                .allowsHitTesting(false)
        }
    }

    private func headerCell(_ column: RadarSortColumn, width: CGFloat) -> some View {
        HStack(spacing: 4) {
            Text(column.title)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .frame(maxWidth: .infinity, alignment: column.isNumeric ? .trailing : .leading)
            Button { toggleSort(column) } label: {
                Image(systemName: sortColumn == column ? (ascending ? "chevron.up" : "chevron.down") : "arrow.up.arrow.down")
                    .font(.system(size: sortColumn == column ? 9 : 8, weight: .semibold))
                    .foregroundStyle(sortColumn == column ? Color.primary : .secondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 12)
            .accessibilityLabel("Sort by \(column.title)")
            .accessibilityValue(sortColumn == column ? (ascending ? "Ascending" : "Descending") : "Unsorted")
        }
        .padding(.horizontal, 6)
        .frame(width: width, alignment: .leading)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Color.clear)
                .frame(width: 10)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 2).onEnded { value in
                    setWidth(width + value.translation.width, for: column)
                })
                .onTapGesture(count: 2) { autoFit(column) }
                .help("Drag to resize · double-click to fit content")
        }
    }

    private func toggleSort(_ column: RadarSortColumn) {
        if sortColumn == column { ascending.toggle() }
        else {
            storedSortColumn = column.rawValue
            ascending = column == .company || column == .event
        }
    }

    private func setWidth(_ width: CGFloat, for column: RadarSortColumn) {
        var updated = columnWidthOverrides
        updated[column] = min(max(width, column.minimumWidth), column.maximumWidth)
        columnWidthOverrides = updated
    }

    private func autoFit(_ column: RadarSortColumn) {
        let names = signals.map { companyDisplayName(for: $0.symbol) }
        let contentWidths = RadarSignalColumnWidths.contentWidths(
            signals: signals, companyNames: names, currencyRates: currencyRates,
            displayCurrency: displayCurrency,
            fontSize: tableTypography.signalSize
        )
        setWidth(contentWidths[column] ?? column.minimumWidth, for: column)
    }

    private func fittedWidths(availableWidth: CGFloat) -> RadarSignalColumnWidths {
        RadarSignalColumnWidths.fit(
            signals: signals,
            companyNames: signals.map { companyDisplayName(for: $0.symbol) },
            currencyRates: currencyRates,
            displayCurrency: displayCurrency,
            availableWidth: availableWidth,
            overrides: columnWidthOverrides,
            fontSize: tableTypography.signalSize
        )
    }

    private var tableSeparator: some View {
        Rectangle()
            .fill(tableColor(.signalGrid))
            .frame(height: pixel)
            .accessibilityHidden(true)
    }

    private func tableColor(_ role: RadarTableColorRole) -> Color {
        tableColors.color(role, dark: colorScheme == .dark)
    }

    private func isSelected(_ signal: ScanResult) -> Bool {
        signal.symbol == selected?.symbol &&
            signal.signalSource == selected?.signalSource &&
            signal.signalEpochMillis == selected?.signalEpochMillis
    }

    private func companyDisplayName(for symbol: String) -> String {
        let source = companyMetadata[symbol]?.name ?? companyNames[symbol] ?? symbol
        return RadarSearchKeyword.cleanedCompanyName(source, symbol: symbol)
    }
}

private struct RadarSignalItem: Identifiable {
    let signal: ScanResult
    var id: String { "\(signal.symbol)|\(signal.signalSource)|\(signal.signalEpochMillis)" }
}
