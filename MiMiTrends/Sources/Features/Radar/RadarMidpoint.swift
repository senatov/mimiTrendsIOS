import SwiftUI

struct RadarMidpoint: Sendable, Equatable {
    let source: String
    let price: Double
    let time: Date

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
            return Self(source: "SC", price: quote.midPrice, time: time)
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
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .help("Bid/ask midpoint at \(midpoint.time.formatted(date: .omitted, time: .standard)). Event age and movement refer to the original event.")
                .accessibilityLabel("\(midpoint.source) midpoint \(price.formatted(.currency(code: currency)))")
            } else {
                let fallback = RadarSignalPrice.display(signal, rates: rates, currency: currency)
                Text(fallback.text).help(fallback.explanation)
            }
        }.monospacedDigit()
    }
}
