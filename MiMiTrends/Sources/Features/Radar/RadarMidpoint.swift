import SwiftUI

struct RadarMidpoint: Sendable, Equatable {
    let source: String
    let price: Double
    let time: Date
    var venue: String? = nil

    func converted(rates: DisplayCurrencyRates?, currency: String) -> Double? {
        currency == "EUR" ? price : rates?.convert(price, from: "EUR", to: currency)
    }

    func usable(at now: Date, after epoch: Int64) -> Bool {
        price.isFinite && price > 0 && (0...60).contains(now.timeIntervalSince(time))
            && Int64(time.timeIntervalSince1970 * 1000) > epoch
    }

    static func decode(_ html: String, isin: String, now: Date) -> Self? {
        guard (try? LSChartInstrumentResolver.isin(in: html)) == isin,
              let item = MarketPageHTML.first(#"item="([0-9]+)@1" field="bid""#, in: html) else { return nil }
        func field(_ name: String, suffix: String = "") -> String? {
            MarketPageHTML.first("item=\"\(item)@1\" field=\"\(name)\"[^>]*>([^<]+)</span>" + suffix, in: html)
        }
        guard let bid = field("bid", suffix: #"\s*€"#).flatMap(MarketPageHTML.germanNumber),
              let ask = field("ask", suffix: #"\s*€"#).flatMap(MarketPageHTML.germanNumber),
              bid > 0, ask >= bid, let clock = field("midTime"),
              let stamp = MarketPageHTML.quoteTime(clock, now: now) else { return nil }
        return Self(source: "L&S", price: (bid + ask) / 2, time: Date(timeIntervalSince1970: Double(stamp)/1000))
    }

    nonisolated static func load(_ isin: String, broker: Bool) async throws -> Self? {
        if broker {
            #if os(macOS) && (DEBUG || DEVELOPER_ID_DMG)
            let quote = try await ScalableCLI.quote(isin: isin)
            guard !quote.outdated, quote.currency == "EUR", let time = quote.quotedAt else { return nil }
            return Self(source: "SC", price: quote.midPrice, time: time, venue: quote.venue)
            #else
            return nil
            #endif
        }
        let url = URL(string: "https://www.ls-tc.de/de/aktie/")!.appending(path: isin)
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        let (data, response) = try await BrowserPageRequest.send(request, using: .shared)
        guard let http = response as? HTTPURLResponse else { return nil }
        if [403, 429].contains(http.statusCode) { throw RadarSourceError.rateLimited }
        guard http.statusCode == 200, http.url?.host == url.host, http.url?.scheme == "https",
              data.count < 3_000_000 else { return nil }
        return decode(String(decoding: data, as: UTF8.self), isin: isin, now: Date())
    }
}

extension RadarView {
    var quoteTargets: [String] {
        let visible = visibleSignals
        let upcoming = (marketCycle?.urgentSymbols ?? []) + (marketCycle?.prioritySymbols ?? [])
            + (marketCycle?.candidates.prefix(6).map(\.symbol) ?? [])
        let candidates = visible + Array(watchRows.filter { $0.isSavedWatch != true }.prefix(6))
        let ids = candidates.compactMap { $0.instrumentISIN ?? marketCycle?.instrumentISINs[$0.symbol] ?? historyInstrumentISINs[$0.symbol] }
        let more = upcoming.compactMap { marketCycle?.instrumentISINs[$0] }
        var seen = Set<String>()
        return Array((ids + more).filter {
            $0.wholeMatch(of: /[A-Z]{2}[A-Z0-9]{9}[0-9]/) != nil && seen.insert($0).inserted
        }.prefix(24))
    }

    func followQuotes(broker: Bool) async {
        guard scenePhase == .active, ProcessInfo.processInfo.environment["MIMITRENDS_TEST_HOST"] != "1" else { return }
        var attempted: [String: Date] = [:]
        var cursor = 0
        var history = QuoteJumpHistory()
        while !Task.isCancelled {
            let targets = quoteTargets
            let primary = Array(targets.prefix(3))
            let rest = Array(targets.dropFirst(3))
            let offset = cursor % max(1, rest.count)
            let queue = primary + rest.dropFirst(offset) + rest.prefix(offset)
            let now = Date()
            let enabled = broker ? brokerEnabled : providerStartupReady && MarketProviderAccess.isOperational(.langSchwarz)
                && LangSchwarzMarketSession.isQuoteVenueOpen(at: now)
            if enabled, let isin = queue.first(where: { now.timeIntervalSince(attempted[$0] ?? .distantPast) >= 20 }) {
                if let index = rest.firstIndex(of: isin) { cursor = index + 1 }
                attempted = attempted.filter { now.timeIntervalSince($0.value) < 20 }
                attempted[isin] = now
                do {
                    if let quote = try await RadarMidpoint.load(isin, broker: broker),
                       !Task.isCancelled, quote.usable(at: Date(), after: 0) {
                        var values = broker ? brokerQuotes : venueQuotes
                        values = values.filter { $0.value.usable(at: Date(), after: 0) }
                        if quote.time > (values[isin]?.time ?? .distantPast) { values[isin] = quote }
                        let symbol = (visibleSignals + watchRows).first {
                            ($0.instrumentISIN ?? marketCycle?.instrumentISINs[$0.symbol] ?? historyInstrumentISINs[$0.symbol]) == isin
                        }?.symbol ?? marketCycle?.candidates.first { $0.isin == isin }?.symbol
                        if let symbol, let jump = history.record(quote, isin: isin, symbol: symbol,
                                                               settings: RadarScanPreferencesStore.load()),
                           jump.signalEpochMillis > (quoteJumps[isin]?.signalEpochMillis ?? 0) {
                            quoteJumps[isin] = jump
                        }
                        if broker { brokerQuotes = values } else { venueQuotes = values }
                    }
                } catch RadarSourceError.rateLimited {
                    try? await Task.sleep(for: .seconds(300))
                } catch {
                    if broker { try? await Task.sleep(for: .seconds(60)) }
                }
            }
            do { try await Task.sleep(for: .seconds(broker ? 3 : 2)) } catch { return }
        }
    }
}

struct RadarPriceCell: View {
    @Environment(RadarTableColorStore.self) private var colors
    @Environment(\.colorScheme) private var scheme
    let signal: ScanResult
    let midpoint: RadarMidpoint?
    let rates: DisplayCurrencyRates?
    let currency: String

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let event = signal.currentPriceAtMillis ?? signal.signalEpochMillis
            if let midpoint, midpoint.usable(at: context.date, after: event),
               let price = midpoint.converted(rates: rates, currency: currency) {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(price, format: .currency(code: currency))
                    Text("\(midpoint.source) · \(Int(context.date.timeIntervalSince(midpoint.time)))s")
                        .font(.footnote).foregroundStyle(colors.color(.signalMutedText, dark: scheme == .dark))
                }
                .help("Bid/ask midpoint at \(midpoint.time.formatted(date: .omitted, time: .standard)). Event age and movement refer to the original event.")
                .accessibilityLabel("\(midpoint.source) midpoint \(price.formatted(.currency(code: currency)))")
            } else {
                let fallback = RadarSignalPrice.display(signal, rates: rates, currency: currency)
                // Keep both baselines stable when a midpoint arrives or expires.
                VStack(alignment: .trailing, spacing: 1) {
                    Text(fallback.text).help(fallback.explanation)
                    Text("0").font(.footnote).hidden().accessibilityHidden(true)
                }
            }
        }
        .lineLimit(1)
        .monospacedDigit()
        .foregroundStyle(colors.color(.price, dark: scheme == .dark))
    }
}

/// Compare a single venue's latest log return with its own recent, time-scaled increments.
struct QuoteJumpHistory {
    private var samples: [String: [RadarMidpoint]] = [:]

    mutating func record(_ point: RadarMidpoint, isin: String, symbol: String,
                         settings: RadarScanPreferences) -> ScanResult? {
        let key = [point.source, point.venue ?? "", isin].joined(separator: "|")
        samples = samples.filter { point.time.timeIntervalSince($0.value.last?.time ?? .distantPast) < 600 }
        var rows = samples[key] ?? []
        guard point.price.isFinite, point.price > 0, point.time > (rows.last?.time ?? .distantPast) else { return nil }
        if point.time.timeIntervalSince(rows.last?.time ?? .distantPast) > 90 { rows.removeAll() }
        samples[key] = Array(rows.suffix(59)) + [point]
        guard let last = rows.last, point.price >= settings.minimumPrice else { return nil }
        let seconds = point.time.timeIntervalSince(last.time)
        let change = (point.price / last.price - 1) * 100
        guard seconds >= 5, change >= settings.risePercent || change <= -settings.crashPercent else { return nil }
        let baseline = zip(rows, rows.dropFirst()).compactMap { a, b -> Double? in
            let elapsed = b.time.timeIntervalSince(a.time)
            guard elapsed >= 5 else { return nil }
            return log(b.price / a.price) / sqrt(elapsed)
        }
        guard baseline.count >= 12 else { return nil }
        func median(_ values: [Double]) -> Double {
            let sorted = values.sorted()
            return (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
        }
        let center = median(baseline)
        let scale = median(baseline.map { abs($0 - center) }) / 0.6745
        let deviation = log(point.price / last.price) / sqrt(seconds) - center
        guard deviation * change > 0, abs(deviation) >= 3.5 * scale else { return nil }
        let stamp = Int64(point.time.timeIntervalSince1970 * 1000)
        var row = ScanResult(symbol: symbol, price: point.price, priceCurrency: "EUR", anomalyScore: abs(change),
            priceAnomaly: nil, volumeAnomaly: nil, rangeAnomaly: nil, relativeVolume: nil,
            candleBodyRatio: 0, windowChangePercent: change, windowVolume: 0, sessionVolume: 0,
            sessionTurnover: 0, signalAgeMinutes: 0, signalSource: point.source + " quote jump",
            updatedAtMillis: stamp, dataStatus: "MIDPOINT_JUMP", signalWindowLabel: "\(Int(seconds))s",
            signalPrice: last.price, signalEpochMillis: stamp)
        row.instrumentISIN = isin
        return row
    }
}
