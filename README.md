# mimiTrends-iOS

See [Radar mathematical methods](Docs/RadarMathematicalMethods.md) for formulas, examples, implementation links and references.

**macOS download:** [Latest release and notarized DMG](https://github.com/senatov/mimiTrendsIOS/releases/latest) · [All releases](https://github.com/senatov/mimiTrendsIOS/releases). Open the latest release and expand **Assets** to find the DMG. The Mac build requires macOS 27 or newer; the iPad App Store build is not published yet.
**Chart shortcuts:** [Choose a chart site or refresh the chart in Radar](Docs/ChartLinks.md). Right-click a signal on Mac or touch and hold it on iPad. Set the default under **Settings → Chart links**.


This repository is the starting point for a native MiMiTrends application. iPadOS 27 is the primary development target; macOS 27 is an optional destination. The iOS app still supports iPhone. The existing Kotlin/JavaFX desktop application remains in the separate `mimiTrends` repository.

The repository, Xcode project, run scheme, and native app are named `mimiTrends-iOS`. The Kotlin/JavaFX desktop app is named MiMiTrends. The native app retains its existing bundle identifier so development installations and local data keep the same app identity.

The window title shows the app version, local build date, and compiling Mac's Computer Name. Xcode records the latter two in the app bundle during every build; the date and workstation are visible to anyone who receives that build. The Mac toolbar keeps a compact app/version badge. Radar places Memory at the lower left and Threads at the lower right below the chart. Each card retains 24 samples and opens resource details when clicked. Sampling pauses outside the active Radar workspace. Hover over the app badge for the complete build title and over Memory for its compressed-memory detail.

Restore button defaults in Settings to use blue text and icons, a light gray background, gray shadows and a 9-point corner radius.

The chart header stays on one line, scrolls horizontally when space is limited and groups instrument details on the left, with view actions next to the period selector at the right edge. Import CSV files in Settings. Chart actions share a common size. Radar selection, chart changes and the workspace switcher respect Reduce Motion.

In **Settings → Color Table**, adjust the panel border, the grid for each table and the selected row border independently. The **Share price** color applies to the price column and chart prices. The price column reserves a second line for the quote source and age so that quote updates do not move adjacent rows. The preview uses the live Radar font, selected fill and outline. Chart labels share the rise, fall, secondary text and action colors with Radar. Chart status and amber labels have separate controls.

Settings includes Scanner, Rapid moves, Chart links, Market data providers, Currency, Appearance, and Color Table. On macOS, **Memory and Threads** lets you show or hide each Radar indicator, choose a sampling interval from 0.5 to 12 seconds, and preview graph, line, value and caption colors and text sizes. Defaults are 5 seconds for memory and 10 seconds for threads. Restoring one card leaves the other unchanged. Radar scans fresh Yahoo minute candles with optional volume. It does not require a provider account. The selected symbol, chart range, Settings section, appearance, and Radar panel sizes survive relaunches.

## Screenshots

### Radar dashboard with EUR prices and insider signals

All prices are displayed in EUR (converted from source currency using ECB reference rates). InsiderHawk badges show recent Form 4 insider buys and sells.

![Radar dashboard with EUR prices and insider signals](Docs/images/radar-main.png)

### Signal list with insider badges and watch candidates

The signal list shows insider disclosures, watch candidates, and confirmed candle signals. Prices in the Price column are displayed in the selected display currency (EUR by default).

![Signal list with insider badges](Docs/images/radar-signals.png)

## Purpose and market data

MiMiTrends is an independent software demonstration and educational research project. It illustrates market-data integration, statistical price-movement analysis and visualization. It is not an exchange data distribution service, a trading platform, or investment advice; it does not place orders.

The source repository and application bundle do not include EIX market-data files or a precomputed EIX instrument list. Test examples use constructed data. During use, each installation requests data directly from third-party providers. For the EIX instrument check, the app downloads a temporary pre-trade file on the user's device, extracts only distinct ISINs (not prices, quantities or order-book records), removes the downloaded file and keeps the resulting identifiers in a separate local cache for up to 48 hours. The cache is not part of the distributed app and is not uploaded to a MiMiTrends server.

Third-party data and services remain subject to their respective terms and applicable law. Free access to data is not a license to redistribute it. Demonstration use does not establish permission for any particular provider or use case. See [Radar candidate pool](Docs/DynamicScanPool.md#data-and-distribution) for the EIX-specific distinction.

## Current scope

- A shared SwiftUI app target for iPad, iPhone, and Mac, with a connected iPad selected by the local command-line scripts.
- An adaptive Radar dashboard with recent candle signals, source status, a selectable minute-candle chart, a local watchlist, and a Scalable transaction CSV importer.
- A radar session lifecycle hook that stops scanning whenever the app leaves the foreground.
- Shared market models for provider instruments, quotes, minute bars, and scan results.
- An XcodeGen project specification and GitHub Actions build workflow.

While the app is active, Radar scans a pool of up to 255 US and German shares selected from TradingView activity and volatility rankings and observed in the public EIX pre-trade file. It uses completed Yahoo minute candles to detect rapid drops, confirmed reversals, and sustained rises. For German listings, real-time Lang & Schwarz mid-quote samples are aggregated into minute bars and merged over the ~15-minute-delayed Yahoo feed, so German signals fire without the Yahoo delay. Candidates without a matching EIX ISIN are skipped before the pool is capped, allowing the next eligible shares to take their places. The chart displays saved minute candles and daily summaries with EMA 9/21 and reported volume. Each minute bar stores its actual trading currency; display conversion uses ECB reference rates. Scalable CSV trades are stored in their own database.

Open Radar during market hours to scan automatically. No API key or webhook secret is required.

### Upcoming Market Events

Open **Events** to check the selected Radar ticker and saved US watchlist, or enter a US ticker and choose **Check**. The default filter shows planned insider purchases. Turn it off to see sales and ambiguous disclosures. Expand the excerpt and open the original filing to verify dates, quantities and conditions. These disclosures do not prove execution. Radar tracks executed trades separately from these plans.

### Insider trades in Radar

**Settings → Rapid moves → Insider trades** defaults to on and respects an explicit opt-out. [InsiderHawk terms](https://insiderhawk.com/terms) require prior written consent for automated access. It checks the buys and sells tables at launch, every 5 minutes while running in the foreground and on return if overdue. iPadOS suspension pauses polling.

The first check covers the last 24 hours by filing timestamp. Each side compares its latest table with the last successful check and reconciles late or corrected entries. The reader follows the site's filing-time cursor until it crosses the cutoff or exhausts the feed. Pages overlap to retain filings sharing a timestamp. A failed page leaves that side's checkpoint unchanged for the next attempt. Check Settings for errors. The local SQLite database keeps a rolling day of disclosures keyed by accession and direction. Hiding a ticker suppresses its current disclosures across restarts without suppressing new filings or independent price signals.

Radar shows an InsiderHawk row only when its ticker resolves through the full listing directory to an ISIN in the current EIX snapshot. The directory refresh is awaited for this check even when TradingView scanning is disabled, and is deliberately independent of the smaller large-cap scan pool. Unknown or ambiguous tickers and ISINs outside EIX are hidden; if the directory or EIX snapshot is unavailable, rows stay hidden until verification succeeds and Radar explains the empty filter result rather than presenting unsupported securities as actionable candidates.

Open the badge on a row or chart for the reporting person, date, shares, reported price, value and Form 4 link. SEC Form 4 prices are reported in USD and converted to the selected display currency (EUR by default) using ECB reference rates. The app uses the SEC ticker directory for filing links and falls back to EDGAR search when an issuer is unknown.

The app retrieves public [SEC submissions](https://www.sec.gov/search-filings/edgar-application-programming-interfaces) without an API key. For each matching ticker it examines up to three recent 10-Q/10-K reports including amendments within 205 days for tagged Item 408 plans, plus two 8-K filings with items 7.01 or 8.01 within 120 days and linked HTML exhibit 99.1 when needed. English wording and tagging vary. Unsupported formats, missing dates, completed trades and later amendments can cause missed or outdated entries. This is a targeted search, not an exchange-wide feed.

Plans with recognized expiry dates remain visible through that UTC date. Without an expiry, the app uses 30 days from filing or a later explicitly announced first window. A matching termination with the same ticker, individual and adoption date suppresses a plan. The app spaces requests by at least 400 ms and pauses for five minutes after HTTP 403 or 429. Partial failures are shown alongside the number of checked filings.

### Radar signals

Radar uses completed prices for statistical candle signals. Volume and turnover are optional context. The candidate universe still has its own liquidity filters. Sharp candles require at least 0.75% in either direction. Fast Rise looks for a distributed gain of at least 1% over five consecutive minutes. Stricter user thresholds apply to both. A sharp body spans at least 65% of its candle range. Its absolute return must rank in the top 2% of 200–1,200 earlier observations. A steady rise uses the configured trend window and historical five-minute volatility.

REBOUND and PULLBACK use a [directional change](https://doi.org/10.1080/14697688.2019.1669809) from a local closing extreme. Both legs must clear the configured rise/drop thresholds within their respective windows (five minutes by default). The return leg must recover at least half the previous leg. Radar compares its absolute return with earlier returns of the same duration, excluding gaps and the event itself. It requires (1 + number of equally large or larger returns) / (1 + sample size) ≤ 0.02. This historical rank is not a forecast.

L&S and SC quote jumps are separate, transient signals. Each ISIN and venue needs at least 12 prior log returns scaled by the square root of elapsed seconds. A new move must exceed the percentage floor and deviate in its direction from the historical median by at least 3.5 [scaled median absolute deviations](https://www.itl.nist.gov/div898/software/dataplot/refman2/auxillar/mad.htm). Gaps over 90 seconds reset the sample. Quote jumps expire after 90 seconds. Separately, L&S EUR mid-quote samples are aggregated into minute bars for German listings whose Yahoo symbol mapping is known; these bars supplement the delayed Yahoo feed for candle detection. L&S bars carry no volume (marked missing), so volume-dependent detectors rely on Yahoo data. These thresholds are heuristics.

The Developer ID macOS DMG and the unsandboxed local macOS Debug build support optional quotes through the [official Scalable CLI](https://github.com/ScalableCapital/scalable-cli). Enable CLI access in Scalable's web settings under **Profile → Security → Agentic Investing**, run `sc login --local-read-only` in Terminal, and confirm the sign-in in your browser. Then choose **Connect Scalable** in the app's provider settings to verify the local session and enable quotes. Radar checks visible rows and upcoming candidates by ISIN. For the selected signal it also checks the broker quote and displays the broker's midpoint, venue, timestamp, and stale status. **Disconnect Scalable** stops the app's quote requests. The CLI manages its session separately. The integration starts disabled. iPad and the sandboxed Mac App Store build use the regular Radar sources.

EIX membership is an exchange-data check, not a guarantee that a security can be bought through Scalable or that a quote is currently executable. To import Scalable history from a file, open **Settings → Market data providers → Scalable trade history** and choose a CSV export. The importer follows the desktop semicolon-separated format, reads German decimal values and Europe/Berlin timestamps, and ignores cancelled rows and duplicate trades. The completion report lists imported buy/sell/other entries, cancelled rows, duplicates in the file, and trades already imported. Invalid files stop with a row-specific error and are not partially saved.

The chart loads saved minute bars for intraday ranges and summarizes them by trading date for 1W and 1Y. The scanner's local minute cache retains 30 minutes, so the chart checks coverage of the whole selected range instead of mistaking a fresh last candle for a complete 1H/3H/1D history. When coverage is incomplete, Yahoo history is merged with saved candles; saved real-time candles win for duplicate minutes. Yahoo's historical response is cached for five minutes while saved candles continue refreshing every 30 seconds. Reported volume is drawn only for bars with reported volume. Each candle is converted from its own provider-reported currency when ECB reference rates are available, and converted candles retain the display currency. L&S quote samples have a separate 30-minute retention limit; that chart offers only Latest and 30M so it does not present partial samples as a covered 1H/3H/1D history.

Radar is designed to be approachable for people new to market terminology: each signal appears with the measured price move and time window, and the table explains how to read those values in plain language. Signals describe recent activity; they are not forecasts or buy/sell instructions.

## Diagnostics

Diagnostic timestamps use UTC with milliseconds. HTTP 2xx responses under one second are summarized per host as `fast-success` after 60 seconds or when entering the background. The mean and maximum cover only these fast responses. Slower responses, non-2xx statuses and transport failures retain individual records. Responses taking at least three seconds are warnings. For individual request starts, fast responses and accepted Yahoo candles, launch with `MIMITRENDS_VERBOSE_LOG=1`. Request targets omit query strings, user credentials and fragments.

During active Radar scans, `candidate-scan` reports candidate preparation time in milliseconds (`elapsedMs`), process memory footprint in MiB (-1 if unavailable), cached EIX membership count and cancellation state every five minutes and for scans taking at least three seconds. Compare repeated samples under similar workloads. This duration includes provider waits and does not measure UI stalls. Database opening failures include the stage and SQLite code. A zero code can accompany an application-level schema rejection.

Radar keeps a validated EIX snapshot over the Berlin weekend and still attempts a refresh if no usable snapshot exists. L&S requests EUR/USD conversion only when a bid field contains a dollar sign. A 403 pauses that region for five minutes within the quote source while other regions can continue. Yahoo candle rejections include the market phase and reason. Stale bars outside regular hours are informational and remain excluded from signals.

The Mac build writes a bounded diagnostic log to `/tmp/mimiTrendsiOS-$(id -u)/mimiTrendsiOS.log`. Run `tail -F /tmp/mimiTrendsiOS-$(id -u)/mimiTrendsiOS.log` while exercising Charts or Radar. The log records chart bar counts, discovery refreshes, scanner progress, and failures. It does not track Scalable account sign-in. It never records credentials. When the file reaches 4 MB, the previous file becomes `/tmp/mimiTrendsiOS-$(id -u)/mimiTrendsiOS.previous.log`.

If the Mac sandbox or directory permissions prevent use of the private folder under `/tmp`, the app uses its own temporary directory. The `diagnostics-ready` event in the system Console reports the exact path. On iPad and iPhone, the file is `mimiTrendsiOS.log` in the app container's `tmp` directory; for a Simulator, locate the container with `xcrun simctl get_app_container booted org.senatov.mimitrends.apple data`. Review local symbols and diagnostics before sharing them.

Radar gives the signal list the main width and places the selected-symbol chart below. Click or tap a row once to select it. With the list focused, use Up and Down to follow the current sort order. Sources shows TradingView candidate discovery, Yahoo candle scanning, Lang & Schwarz quote status, and the EIX-filtered candidate list. Saved signals remain in local history but appear in Radar only when their symbol is in the current TradingView candidate set and its ISIN occurs in the EIX file. Company names are resolved from candle metadata when ranking pages provide only a ticker. The Rumors sheet gathers ticker-specific Yahoo Finance news, with Benzinga and wallstreetONLINE coverage where available; each item keeps its publisher and article link. News is sorted newest first and duplicate links are removed.

**Display currency:** The app starts in EUR. Choose another currency at any time under **Settings → Currency** from the 30 currencies supported by the European Central Bank (ECB) reference feed. The choice is saved. Radar signal prices, ranking-candidate quotes, chart candles and EMA lines, chart inspection values, insider trade details, and imported trade overlays display in that currency. The app fetches the ECB daily XML reference rates, caches them locally for up to seven days, and labels approximate conversions with the ECB rate date. Each stored minute bar carries its actual trading currency (read from the provider metadata), so bars from different exchanges are never mixed under an assumed currency. If a necessary rate is unavailable, the affected display shows a dash or waits for rates rather than silently showing a different currency. These conversions are informational and are not quotes on a local exchange.

On startup, Radar loads saved signals from its local database, then displays only those that pass the current EIX and candidate check. The table can remain empty until the EIX file and TradingView candidates have loaded. When a visible saved signal row appears, an asynchronous task checks for that symbol's minute bars in SQLite and requests Yahoo bars only when none are stored, with a 15-minute retry limit and shared rate-limit cooldown. Independent candidate discovery continues in the background so an empty signal list can still gain new detections. Its full 16-symbol pass is spread across minute-spaced batches to limit Yahoo requests, and source telemetry reports its provider status without a startup progress panel.


Radar and its watchlist editor use adaptive system content surfaces. Accent colors indicate controls or market signal meaning rather than tinting entire data panels.



Radar refreshes its TradingView candidates at startup and about every 10 minutes while the app is active. It requests TradingView's Germany and USA activity and volatility screeners, restricts the results to Xetra, NASDAQ, NYSE and NYSE American shares with Yahoo-compatible symbols, and requires a price of at least 5 and market capitalization of at least 100 million in the market currency. German shares need daily traded value of at least 500,000 EUR; US shares need at least 1 million USD. Volatility candidates additionally need daily volatility of at least 1% and relative volume of at least 0.5 for Germany or 0.2 for the US. The app also reads the newest day's opening [EIX pre-trade file](https://european-investor-exchange.com/de/pretrade) and matches candidates by ISIN. Up to 96 active US shares and 64 active German shares take priority; volatility candidates fill the remaining slots in a deduplicated pool of at most 255 symbols. The EIX set refreshes about every 6 hours on trading days and its last successful snapshot remains usable for up to 48 hours; a failed request retries after five minutes. If no valid EIX set is available, no candidates or saved signals are shown. The public pre-trade file is a conservative observation set rather than a complete broker catalogue: a missing ISIN does not prove that Scalable or another venue cannot trade the share. If the volatility screener is unavailable, Radar reads the first 100 rows of each configured volatility page, but rows without an ISIN cannot pass the EIX check. A failed TradingView refresh retains the last successful list for up to one day and retries after one minute. Yahoo price signals use completed candles. Volume is optional. German candidates enter the candle scan during the regular Xetra session, while US candidates are eligible during premarket, regular trading and after-hours. The two TradingView page URLs can be checked and edited under provider settings as volatility fallbacks.

TradingView's terms restrict automated data collection, including page parsing and undocumented endpoints. Confirm the intended access and data-use rights before distributing this build.

Lang & Schwarz has a foreground quote adapter for its Germany, STOXX 50, and Europe pages. It refreshes about every 30 seconds, accepts only fresh bid/ask rows, converts USD rows using a fresh EUR/USD quote, and saves the normalized EUR observations in local quote storage. For German listings whose L&S path → Yahoo symbol mapping is known, EUR mid-quote samples are also aggregated into minute bars (OHLC from mid-prices, volume marked missing) and stored in the shared bar store. When these real-time bars are fresh (under two minutes old), the candle scanner merges them over the ~15-minute-delayed Yahoo feed and evaluates at the current time instead of the delayed evaluation time. L&S bars carry no volume, so volume-dependent detectors still rely on Yahoo data. A failed page refresh retains prior observations for diagnostics and backs off for five minutes. Website quotes can lag executable prices and their use in a distributed app requires a separate rights review.

To save a symbol, tap **Edit watchlist** in Radar, enter its ticker, and tap **Add**. The watchlist sheet shows saved symbols and their insertion dates. Use a row's pencil button to correct its ticker without changing its saved order. Select a saved symbol to put it on Radar; Use the row's trash button, or swipe the row on iPad, to delete it. These symbols stay in the app's local SQLite container and are not synchronized between devices.

## Run from the command line

Requires Xcode 27. To run on a connected iPad, enable Developer Mode on the device and configure Apple Development signing for the project team. An iPadOS 27 Simulator runtime is needed for simulator testing and CI. XcodeGen is needed only to regenerate the checked-in Xcode project (`brew install xcodegen`). Run the commands below from the repository root:

```zsh
zsh Scripts/run_ios.zsh
```

This builds, installs, and launches the app on the single paired iPad running iPadOS 27. Set `IPAD_UDID` if more than one eligible iPad is paired. To use a simulator instead, set `SIMULATOR_UDID` to an installed iPad simulator's UDID; the script then boots and launches that simulator.

All builds use this repository's ignored `DerivedData/` directory. They do not clear shared Xcode caches, modify other repositories, sign an App Store distribution binary, or upload one. Connected-iPad builds use the configured Apple Development team; simulator builds use local ad hoc signing so Keychain works during development. The generated Xcode project is committed so it can also be opened directly in Xcode.

## Scripts and macOS release

Run these commands from the repository root. `Scripts/_common.zsh` supplies the shared project paths and selects an eligible iPad or simulator. The scripts use the single generated `mimiTrends-iOS.xcodeproj`. Regenerate it through `Scripts/generate_project.zsh` after adding source files.

| Script | What it does and when to use it |
| --- | --- |
| `_common.zsh` | Internal helper sourced by the other shell scripts; checks Xcode and the project, selects a paired iPad or iPadOS 27 simulator, and boots a simulator when needed. Do not run it on its own. |
| `generate_project.zsh` | Regenerates the canonical Xcode project from `project.yml` and mirrors it into the legacy project after source files or project settings change. CI runs it before building. Requires XcodeGen. |
| `build_ios.zsh` | Builds for a paired iPad with Apple Development signing; `Release` selects the Release configuration. `SIMULATOR_UDID` or `CI=true` selects an ad hoc signed simulator build. It does not install the app. |
| `run_ios.zsh` | Builds, installs, and launches on the selected iPad; with `SIMULATOR_UDID`, boots and uses that simulator. Use it to check the running iPad UI. |
| `test_ios.zsh` | Runs the native XCTest suite on the selected iPad or simulator. CI uses a simulator. |
| `build_macos.zsh` | Builds an unsigned Mac app in Debug or `Release`. Use it for compilation checks; an unsigned build is not a distributable DMG. |
| `run_macos.zsh` | Stops this checkout's existing Mac app, builds Debug, signs it with the local Developer ID identity and sandbox entitlements, then launches and checks the app process. Requires macOS 27 and a matching signing identity. |
| `check_macos_sandbox.zsh` | Checks the entitlement plist and **Release** Mac build settings for sandbox, outbound network, selected-file read access, bundle ID, and product name. It checks configuration, not runtime permissions. |
| `write_build_info.zsh` | Xcode build phase, run automatically, that writes build date and the compiling Mac's Computer Name into `BuildInfo.plist` for the window title. |
| `release_version.py` | Internal release helper that validates four single-digit version components, calculates carry after 9, and synchronizes `MARKETING_VERSION` and numeric build version in `project.yml` and both checked-in projects. `current` and `next` are available for inspection. |
| `release_notes.py` | Selects the last published release tag on the current history and writes release notes containing every commit subject and body since that tag, in chronological order. |
| `render_app_assets.zsh` | Renders the SVG app icon into the macOS sizes and opaque iPad/iPhone icon, and the static DMG Finder background. Requires `rsvg-convert` and ImageMagick. |
| `build_installer_dmg.zsh` | Builds a DMG from an existing app bundle, saves the custom Finder background and icon positions, validates the saved window settings, then verifies the compressed image. The release script calls it automatically; it can also build a local test DMG without publishing a release. |
| `release_macos.zsh` | On a clean `main`, calculates the next version, regenerates the project, builds and Developer ID signs Release with Hardened Runtime and CLI support, creates a DMG, submits it to Apple, staples and verifies it, then commits the version and generates notes from all commits since the previous published release. It opens the notes in Zed Preview with `zed-preview --wait` so you can edit them before the script pushes the matching tag and publishes the DMG. `--dry-run` reports the next and previous release versions without opening an editor. |

Examples:

```zsh
zsh Scripts/generate_project.zsh
SIMULATOR_UDID=YOUR_IPAD_SIMULATOR_UDID zsh Scripts/test_ios.zsh
zsh Scripts/build_macos.zsh Release
zsh Scripts/check_macos_sandbox.zsh
zsh Scripts/render_app_assets.zsh
zsh Scripts/release_macos.zsh --dry-run
zsh Scripts/release_macos.zsh
```

The release script requires Xcode, XcodeGen, the `zed-preview` command from Zed Preview, an authenticated GitHub CLI, a Developer ID Application certificate for the team in `project.yml`, and a usable `notarytool` Keychain profile. It uses this Mac's existing `MiMiNotary` profile by default and checks access before building; set `MIMITRENDS_NOTARY_PROFILE` only to use a different profile. Apple's [notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow) explains how profiles are stored; credentials stay in Keychain. `MIMITRENDS_MAC_SIGN_IDENTITY` can select a different installed identity for the same team. The version and GitHub Release title use exactly `0.0.0.0`: `0.0.1.9` advances to `0.0.2.0`. The script considers existing tags and releases, refuses to wrap after `9.9.9.9`, and stops before publication if signing, notarization, stapling, or verification fails. Release notes, DMGs, and notarization results stay under ignored `DerivedData/Releases/`. For the first release, notes include the full commit history; later releases include commits after the previous published release tag.

The Mac DMG contains the app and an Applications shortcut in a custom Finder window. Its colored arrow is part of the static background image; Finder does not animate that image. The build fails if Finder does not save the background, and the DMG stores its window settings with the tab bar disabled. No installer helper runs when the user opens the DMG.

## App Store preparation

The current app is a development skeleton and is **not ready for App Review**: position reconciliation, broader scanner behavior, and provider data rights remain incomplete; Scalable CSV transaction import is available in Settings. Apple's [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/) require a complete, useful app, and the Mac App Store also requires sandboxing and Xcode-based packaging.

- The Xcode Mac App Store configuration uses [App Sandbox](https://developer.apple.com/documentation/xcode/configuring-the-macos-app-sandbox) with outgoing network access, read-only access to user-selected import files, and a temporary exception for two diagnostic log files in the user's home directory. It requests no unrestricted folder or incoming network access. The Developer ID DMG uses Hardened Runtime and runs outside App Sandbox. On first launch it copies the previous sandboxed release’s data into `~/Library/Application Support/mimiTrendsiOS Data`. See [Storage and desktop data migration](Docs/DataStorage.md) for the planned container layout and migration rules.
- The iOS and macOS apps use SwiftUI and system APIs; the former JVM/JavaFX runtime is not bundled.
- The native app uses `org.senatov.mimitrends.apple` on both platforms so it can coexist with the existing macOS JVM app.
- The scripts produce local iPad, simulator, and Mac development builds. For App Store distribution, archive with Xcode, validate the archive, and submit through App Store Connect. Development and local ad hoc signing are not evidence of App Store approval. See Apple's [distribution guide](https://developer.apple.com/documentation/xcode/distributing-your-app-for-beta-testing-and-releases).
- Before submission, complete the market features, review provider data rights and privacy disclosures, test on supported devices, and provide any account or demo access required for review.

## Next implementation stages

Progress and completion gates are tracked in [the porting plan](Docs/PortingPlan.md).

1. Define shared models for instruments, quotes, and signals, with tests against representative desktop outputs.
2. Port one provider adapter and its decoding, with secure credential storage where applicable.
3. Port scanner rules and SQLite persistence incrementally.
4. Complete position reconciliation and signal linking for imported Scalable trades.
5. Validate signed iOS and macOS archives, provider data rights, privacy disclosures, and sandbox behavior before App Store submission.

Scanning runs only while the app is active. No account-backed trade feed or subscription is started.

The chart header separates company identity, ticker, currency, price and data status. The Trades period shows the recent imported holding window with a short time margin instead of applying the rolling 1D cutoff. The Trades overlay toggle appears only for positions overlapping the displayed bars. Signal focus and Full history share a button beside Range. Full history stays visible but disabled when there is no distinct signal interval. The Trades period is limited to the local 30-minute bar cache; direct historical backfill for older broker executions is not currently wired into this view. The normal market scanner still requests regular-session candles.

The 1W and 1Y chart ranges fetch Yahoo daily candles (up to two years for EMA warm-up) when Yahoo market data is enabled. They do not depend on the short-lived local minute-bar cache; when Yahoo is disabled or daily history is unavailable, the chart shows an unavailable-data message instead of presenting a partial local history as a full week or year.

### Radar quote freshness

Radar prioritizes active WATCH rows for repeat candle scans. The Price column can show a newer EUR bid/ask midpoint from Lang & Schwarz (L&S) or a connected Scalable CLI (SC), converted to the display currency when rates are available. The seconds below the price indicate quote age. After 60 seconds Radar falls back to the original price data. Event Age, Move and the sparkline describe the original event. A midpoint cannot confirm candle volume or change the event timestamp.

While active, Radar checks up to 24 distinct ISINs, starting with visible rows and rotating through upcoming candidates. Each venue waits at least 20 seconds before checking the same ISIN again. The actual interval depends on queue length and provider availability.
