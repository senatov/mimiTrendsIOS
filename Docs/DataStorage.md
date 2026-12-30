# Storage and desktop data migration

The Kotlin desktop app currently stores its SQLite database and Java properties files under `~/.mimi/trends/`. The native Apple app uses a different bundle identifier and each installation has its own sandbox container. It must never assume that the desktop path is writable or available, especially on iPhone.

## What can be reused

| Desktop data | Native Apple approach |
| --- | --- |
| `mimitrends.db` | The native app does not import the live desktop database. Completed minute bars are collected from active native sources; Scalable transactions use the broker's CSV export and a separate native importer. Broader migration requires additional schema mapping. |
| `scanner.properties`, `provider-urls.properties`, `weekly-universe.properties` | Import supported keys selectively, validate values, and save native preferences. The `.properties` files are migration inputs, not the native app's permanent configuration format. |
| `ui-state.properties`, `window-state.properties` | Translate only portable preferences such as a selected symbol or chart range. JavaFX window coordinates and table columns do not map directly to iPhone layouts. Radar saves its own wide and stacked divider ratios in native device preferences; it does not reuse desktop pixel positions. |
| `finnhub.properties` and `.env` | Ignored. The native app no longer connects to Finnhub. |
| `exchange-rate.properties` and downloaded market history | Treat data that can be fetched again as cache. Do not mix it with user-created portfolio or watchlist data in a purgeable location. |

The desktop database currently uses WAL mode and contains both reconstructible market data and durable user data such as broker trades. A live `mimitrends.db` file alone may omit recent transactions still in its WAL file. Broader migration should start from a consistent SQLite backup or `VACUUM INTO` snapshot made by the desktop app, check its integrity and `schema_migrations`, then import it into a new native-owned database. The existing desktop schema was previously at migration 21; that number must be checked again when broader migration code is implemented.

The native app stores completed minute bars from Yahoo and Lang & Schwarz in `mimitrends-native.db`, detected signal history in `mimitrends-signals.db`, selected symbols in `mimitrends-watchlist.db`, and imported Scalable transactions in `mimitrends-broker-trades.db`. These databases live in Application Support and have WAL mode and integrity checks. Signal history stores the first accepted result for each symbol, source, and event time so repeated detector evaluations do not create duplicate events. The watchlist is native-owned and does not import or synchronize the desktop list. The trade importer stores the supported transaction fields in a native schema, deduplicates by broker reference and row fingerprint, and commits each file as one transaction. It does not open the live desktop database. Position reconciliation remains limited; chart linking uses the native bar and quote stores.

Radar also keeps TradingView candidate snapshots and a set of ISINs read from the public EIX pre-trade file as JSON under `Application Support/mimitrends-radar-candidates`. Candidate snapshots expire after one day; the EIX set expires after 48 hours. Expired or corrupt snapshots are removed at startup and at most once per hour while Radar is active. These files are reconstructible market data, not watchlist or broker records. Saved signals outside the current EIX-verified candidate set remain in the signal database but are hidden from the Radar list.

Direct Lang & Schwarz and wallstreetONLINE page observations use `mimitrends-quotes.db`, separate from completed trade bars. Its `quote_observations` table stores normalized EUR price and optional EUR bid/ask, original source currency and price, conversion rate and timestamp, provider, instrument identity, and quote time. USD observations without a fresh EUR/USD conversion are rejected before display and storage. Duplicate provider/instrument/time observations are ignored. Lang & Schwarz samples older than 30 minutes and other providers' records older than 72 hours are pruned on each write. The L&S quote chart therefore offers Latest and 30M rather than implying that longer ranges are fully covered. L&S midpoint samples can supplement German candle history, but they carry no volume and do not independently satisfy volume requirements. Minute bars retain their actual source currency, and chart display converts each bar independently when ECB rates are available.

## Native storage locations

- **Application Support:** user-created watchlists, imported trades, durable settings, and their database. Resolve the directory with Foundation's `FileManager` API inside the app container. These records should survive normal cache cleanup and backup.
- **Caches:** downloaded quotes, logos, and market history that the app can obtain again. The system may remove these files. If a future database still mixes durable and cache data, do not put the entire database in Caches or exclude the entire file from backup; split the data first.
- **UserDefaults:** small nonsecret preferences that fit native settings. Keep a versioned mapping from supported Java properties keys for one-time import.
- **Keychain on iPad:** API keys and other credentials. The Mac app uses local app preferences for provider credentials.

Each iPhone, iPad, and Mac installation has its own container. A common source schema does not synchronize the database between devices. Decide on iCloud or a service only if cross-device synchronization becomes a product requirement.

## Developer ID DMG upgrade

The Developer ID DMG runs outside App Sandbox so it can invoke an opted-in local Scalable CLI session. Its Application Support directory is `~/Library/Application Support/mimiTrendsiOS Data`. On first launch it imports preferences and takes consistent SQLite backups of the previous sandboxed release's current databases, including committed WAL data. It copies the trade symbol and discovery snapshots and leaves the original container in place. If migration fails, the startup screen offers a retry before Radar opens.

## Sandbox access

The Mac App Store configuration enables App Sandbox, outgoing network connections for market providers and read-only access to files the user explicitly selects for import. It does not request incoming connections, unrestricted home-folder access, or write access to selected files. Use `fileImporter` for desktop database, settings, or broker CSV import; copy selected data into the container and release any security-scoped access after the import. iOS document selection also yields security-scoped URLs. Additional entitlements should be added only when a feature needs them.

The iOS Simulator build and test scripts use local ad hoc signing so Keychain works during development. The macOS build script produces an unsigned binary; `run_macos.zsh` signs its local Debug build with a stable Developer ID Application identity and the declared sandbox entitlements. Provider credentials on Mac are read from local app preferences, so launch does not request access to former Keychain entries. These development checks do not test App Store distribution signing or prove that every future file and network operation works. Before distribution, run the completed workflows in a distribution-signed sandboxed build and validate the archive in Xcode.
