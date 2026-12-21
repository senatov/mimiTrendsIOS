# Radar mathematical methods

These rules describe the development build. Radar reports an observed price event. A signal carries no probability of a subsequent gain. Candidate selection still applies listing and liquidity checks. Once an instrument enters the scan, volume and turnover are optional context.

## Completed one-minute candles

Use valid, deduplicated regular-session OHLC bars for a single listing. The event clock is the start of a completed minute. For delayed German bars the scanner shifts its evaluation clock. The latest bar must be 60–180 seconds old on that clock.

For a sharp candle, let O, H, L and C be open, high, low and close. Require a positive range and

$$
r=100(C/O-1), \qquad b=|C-O|/(H-L)\ge 0.65.
$$

Apply the higher of 0.75% and the user's directional floor, minimum closing price and the historical rank below. Test the latest three eligible bars, newest first. The latest close must retain at least half the body in the event direction. Relative volume, when available, is the event volume divided by the middle reported volume in the sorted sample (upper middle for an even count).

## Fast rise

Test this pattern before reversals when the configured rise window allows five minutes. Six consecutive completed closes must gain at least 1% and meet the user’s rise threshold and minimum final price. At least four steps must advance, the final close must reach the window high, and no step may contribute more than half the net gain. Net gain must cover at least 80% of the sum of absolute steps. Apply the same historical rank as for a five-minute reversal, using only observations before the first close. These thresholds are heuristics. The longer steady-rise test remains independent.

## Rebound and pullback

[Directional change in intrinsic time](https://doi.org/10.1080/14697688.2019.1669809) defines a reversal relative to a local extreme. Radar adapts that idea to closing prices with bounded windows. Its recovery fraction, historical rank and windows are application choices.

Let A be the preceding high, P the local low and C the latest close for a rebound. For a pullback use the preceding low and local high. Let d be the minutes from P to C.

$$
r_1=100(P/A-1),\quad r_d=100(C/P-1),\quad f=|C-P|/|A-P|.
$$

The legs must have opposite signs and each must clear its directional floor. Require f ≥ 0.5. Search d from one minute through the configured return window. Look back up to the opposite window before P for A (both default to five minutes). Require continuous minutes and P to be the closing extreme across the combined window. Test shorter returns first, before sharp bodies and trends.

For example, 100 → 98 → 99.30 recovers 65% of the drop. The rebound return is 1.327%. The historical test can still reject it.

## Historical rank

Use up to 1,200 earlier bars, strictly before the tested candle or pivot. For a body compare absolute open-to-close returns. For a reversal compare absolute close-to-close returns over exactly d minutes, skipping gaps. With N ≥ 200 usable comparisons and k earlier absolute moves at least as large as the observed one, require

$$
q=(k+1)/(N+1)\le 0.02,\qquad score=100(1-q).
$$

Ties count against the event. With 299 comparisons, five exceedances pass and six fail. Overlapping windows, repeated tests and changing volatility make this a descriptive rank, not a calibrated significance level.

## Steady rise

The configured smooth-rise screen checks duration, gain, continuity and drawdown. Then use non-overlapping five-minute log returns. For m ≥ 40 historical returns h and n ≥ 6 event returns, require

$$
\sigma=\sqrt{\sum h_i^2/m},\qquad G=\ln(C_{end}/C_{start})\ge 2.5\sigma\sqrt n.
$$

G must be positive. Blocks must cover at least 80% of the duration. At least two thirds must rise, each half must contribute at least 20% of G and no block may exceed 35% of G.

## Early venue quotes

Group EUR midpoint observations by provider, venue and ISIN. For midpoint M and elapsed seconds Δt use

$$
M=(bid+ask)/2,\quad x=\ln(M_t/M_{t-1})/\sqrt{\Delta t},\quad
m=\operatorname{median}(x_i),\quad s=\operatorname{median}(|x_i-m|)/0.6745.
$$

Use 12–59 prior increments, excluding the new one. Ignore increments shorter than five seconds. Gaps over 90 seconds reset history. Require the raw percentage floor, a deviation in the same direction as the move and |x−m| ≥ 3.5s. When s is zero the floor and direction checks still apply. The square-root time scaling is a modeling choice. A spread change alone can move a midpoint. Quote signals expire after 90 seconds and never create OHLC bars.

See [NIST scaled MAD](https://www.itl.nist.gov/div898/software/dataplot/refman2/auxillar/mad.htm) and [NIST modified Z-scores](https://www.itl.nist.gov/div898/handbook/eda/section3/eda35h.htm). These references describe statistical tools. Radar's cutoffs have not been validated as trading rules.

## Implementation and tests

- [DirectionalChange](../MiMiTrends/Sources/Scanner/DirectionalChange.swift) and [StatisticalCandleDetector](../MiMiTrends/Sources/Scanner/RadarCandleScan.swift) implement the candle rules.
- [QuoteJumpHistory](../MiMiTrends/Sources/Features/Radar/RadarMidpoint.swift) maintains the rolling venue samples.
- [RadarSignalSelection](../MiMiTrends/Sources/Features/Radar/RadarSignalSelection.swift) checks freshness and midpoint retention after detection.
- [StatisticalCandleTests](../MiMiTrendsTests/YahooCandleSignalPipelineTests.swift) covers missing volume, both reversal directions, time gaps and venue isolation.
