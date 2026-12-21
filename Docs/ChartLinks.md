# Chart links

Right-click a signal on Mac or touch and hold it on iPad. The quick actions at the top open or refresh the chart and copy the ticker, company name, search keyword, or available ISIN. Candidates also provides the copy actions and chart links.

| Action | Result |
| --- | --- |
| Show in Radar Chart | Selects the signal and displays its chart inside Radar. This replaces the old Open Stock command. |
| Refresh Radar Chart | Requests a refresh for the selected signal. The plot can stay the same when no new bars are available. |
| Get Info | Shows the company, ticker and available ISIN. Signals also include the event label and timestamps. |
| Copy Stock Details | Copies the information as plain text. |
| Share Stock Details… | Opens the system share picker with the same text. On Mac, Share and Get Info are at the right of the quick actions. |
| News & Rumors | Shows coverage for the selected company. |
| Open SEC Filing | Opens the purchase report for an insider row. |
| Remove from Radar | Hides an insider row across refreshes and restarts. A new purchase filing can bring it back. |
| Open in … | Choose any of the three sites directly. The starred default appears first. Opening another site keeps the saved default. |

## Choose a default

Open **Settings → Chart links → Default chart site**. The same choice appears under **Market data providers**. Changes are saved immediately. Existing preferences carry over.

- **Yahoo Finance** starts with the ticker. For example, a supported German listing uses its .DE ticker.
- **Lang & Schwarz** uses the ISIN to find the instrument on its site.
- **Tradegate BSX** uses the ISIN to look up the order book and intraday chart.

The default changes external links only. It leaves scanner inputs and saved candles unchanged. Prices and trading hours may differ across venues.

## If a site is unavailable

A disabled item explains whether the ticker is unsupported or an ISIN is missing or invalid. Try another enabled site. Even a valid ISIN does not guarantee a chart at that venue. If the lookup or browser handoff fails, Radar reports “Chart unavailable”. Once the browser accepts a link, the site handles any page errors.
