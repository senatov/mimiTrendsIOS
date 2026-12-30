import Foundation

enum RadarChartCurrency {
    /// Converts each candle from its own provider-reported currency. A missing rate invalidates
    /// the whole series instead of silently dropping candles and presenting a partial chart.
    static func bars(_ bars: [MinuteBar], to target: String,
                     rates: DisplayCurrencyRates?) -> [MinuteBar]? {
        let target = target.uppercased()
        var convertedBars: [MinuteBar] = []
        convertedBars.reserveCapacity(bars.count)
        for bar in bars {
            let source = bar.currency.uppercased()
            if source == target {
                convertedBars.append(bar)
                continue
            }
            guard let rates,
                  let open = rates.convert(bar.open, from: source, to: target),
                  let high = rates.convert(bar.high, from: source, to: target),
                  let low = rates.convert(bar.low, from: source, to: target),
                  let close = rates.convert(bar.close, from: source, to: target)
            else { return nil }
            convertedBars.append(MinuteBar(
                symbol: bar.symbol, minuteEpochSeconds: bar.minuteEpochSeconds,
                open: open, high: high, low: low, close: close,
                volume: bar.volume, volumeStatus: bar.volumeStatus, currency: target
            ))
        }
        return convertedBars
    }

    static func trade(_ trade: BrokerTradePosition, to target: String,
                      rates: DisplayCurrencyRates?) -> BrokerTradePosition? {
        if trade.currency == target { return trade }
        guard let rates,
              let entry = rates.convert(trade.entryPrice, from: trade.currency, to: target) else { return nil }
        let exit = trade.exitPrice.flatMap { rates.convert($0, from: trade.currency, to: target) }
        let profit = trade.profitAmount.flatMap { rates.convert($0, from: trade.currency, to: target) }
        return BrokerTradePosition(id: trade.id, symbol: trade.symbol, quantity: trade.quantity,
                                   entryEpochSeconds: trade.entryEpochSeconds, entryPrice: entry,
                                   exitEpochSeconds: trade.exitEpochSeconds, exitPrice: exit,
                                   profitAmount: profit, profitPercent: trade.profitPercent,
                                   currency: target)
    }
}
