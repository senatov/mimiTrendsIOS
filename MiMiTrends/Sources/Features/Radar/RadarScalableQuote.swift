#if os(macOS) && (DEBUG || DEVELOPER_ID_DMG)
import SwiftUI

struct RadarScalableQuote: View {
    let isin: String
    let signal: ScanResult
    let rates: DisplayCurrencyRates?
    @State private var quote: ScalableCLI.Quote?
    @State private var unavailable = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let quote {
                HStack(spacing: 8) {
                    Text("Scalable mid")
                    Text(quote.midPrice, format: .currency(code: quote.currency))
                    Text(quote.venue)
                    if let quotedAt = quote.quotedAt {
                        Text(quotedAt, format: .dateTime.day().month().hour().minute().second())
                    }
                    if quote.outdated { Text("Stale") }
                }
                if !quote.outdated, signal.currentPrice != nil,
                   let reference = RadarSignalPrice.display(signal, rates: rates, currency: quote.currency)
                       .convertedAmount, reference > 0 {
                    let difference = (quote.midPrice - reference) / reference
                    let label = signal.priceCurrency == quote.currency ? "vs. Radar" : "vs. Radar (ECB conversion)"
                    Text("\(label) \(difference.formatted(.percent.sign(strategy: .always()).precision(.fractionLength(2))))")
                }
            } else if unavailable {
                Text("Scalable quote unavailable")
            } else {
                Text("Checking Scalable quote…")
            }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
        .task {
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            while !Task.isCancelled {
                let latest = try? await ScalableCLI.quote(isin: isin)
                guard !Task.isCancelled else { return }
                quote = latest
                unavailable = latest == nil
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
    }
}
#endif
