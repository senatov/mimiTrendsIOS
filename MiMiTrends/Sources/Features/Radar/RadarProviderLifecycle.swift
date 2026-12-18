import SwiftUI

extension RadarView {
    func refreshCompanyMetadata() async {
        let symbols = [chartSymbol] + visibleSignals.map(\.symbol)
        let cached = await companyMetadataService.cached(symbols: symbols)
        guard !Task.isCancelled else { return }
        companyMetadata = cached
        let loaded = await companyMetadataService.load(symbols: symbols, names: radarCompanyNames)
        guard !Task.isCancelled else { return }
        companyMetadata = loaded
    }

    var insiderSymbols: [String] {
        let selected = chartSymbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let visible = Set((shortlist + visibleSignals).map(\.symbol).filter(MarketCandidateFilter.supportsUSSymbol)).sorted()
        guard MarketCandidateFilter.supportsUSSymbol(selected) else { return visible }
        return [selected] + visible.filter { $0 != selected }
    }

    func discoverInsiderPurchases() async {
        guard scenePhase == .active, ProcessInfo.processInfo.environment["MIMITRENDS_TEST_HOST"] != "1" else { return }
        while !Task.isCancelled {
            do {
                let filings = try await EDGARInsiderService.shared.openInsiderPurchases()
                guard !Task.isCancelled else { return }
                let ranked = shortlist
                for filing in filings {
                    let row = ranked.first { $0.symbol == filing.symbol } ?? filing.disclosureRow
                    let candidates = [filing] + (livePurchases[filing.symbol] ?? [])
                    insiderRows.observe(row, purchases: candidates)
                }
                AppDiagnostics.shared.record(.info, "OpenInsider", "discovery", "symbols=\(filings.count)")
            } catch {
                guard !Task.isCancelled else { return }
                AppDiagnostics.shared.record(.warning, "OpenInsider", "discovery-failed", error.localizedDescription)
            }
            do { try await Task.sleep(for: .seconds(300)) } catch { return }
        }
    }

    func refreshInsiderPurchasesWhileActive() async {
        guard scenePhase == .active else { return }
        let targets = insiderSymbols
        let targetSet = Set(targets)
        livePurchases = livePurchases.filter { targetSet.contains($0.key) }
        guard !targets.isEmpty else { return }
        do { try await Task.sleep(for: .milliseconds(350)) }
        catch { return }
        while !Task.isCancelled {
            var unavailable = 0
            let cutoff = Date.now.addingTimeInterval(-EDGARInsiderService.visibilityInterval)
            for symbol in targets {
                do {
                    let purchases = try await EDGARInsiderService.shared.purchases(for: symbol)
                    guard !Task.isCancelled else { return }
                    if let row = (shortlist + visibleSignals).first(where: { $0.symbol == symbol }) {
                        insiderRows.observe(row, purchases: purchases)
                    }
                    livePurchases[symbol] = purchases.isEmpty ? nil : purchases
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    unavailable += 1
                    let recent = livePurchases[symbol]?.filter { $0.acceptedAt >= cutoff } ?? []
                    livePurchases[symbol] = recent.isEmpty ? nil : recent
                }
            }
            if unavailable > 0 {
                AppDiagnostics.shared.record(.warning, "EDGAR", "insider-refresh-partial",
                                             "unavailable=\(unavailable) targets=\(targets.count)")
            }
            do { try await Task.sleep(for: .seconds(300)) }
            catch { return }
        }
    }

    func refreshLSWhileActive() async {
        guard scenePhase == .active else {
            lsStatus = await lsCandidatePool.stop()
            return
        }
        guard await ensureAutomaticProvidersReady() else { return }
        guard MarketProviderAccess.isOperational(.langSchwarz) else {
            lsStatus = await lsCandidatePool.stop()
            return
        }
        while !Task.isCancelled {
            let status = await lsCandidatePool.refreshIfNeeded()
            guard !Task.isCancelled else { return }
            lsStatus = status
            if chartSymbol.hasPrefix("LS:") { chartRefreshID += 1 }
            do { try await Task.sleep(for: .seconds(30)) }
            catch { return }
        }
    }

    func refreshSignalHistoryWhileActive() async {
        guard scenePhase == .active else { return }
        while !Task.isCancelled {
            await refreshSignals()
            do { try await Task.sleep(for: .seconds(30)) }
            catch { return }
        }
    }

    func scanMarketWhileActive() async {
        guard scenePhase == .active else { return }
        while !Task.isCancelled {
            do {
                let enabledProviders = Set(MarketProvider.allCases.filter { MarketProviderAccess.isEnabled($0) })
                let savedSignals = recentSignals.filter {
                    $0.dataStatus == StatisticalCandleDetector.priceStatus ||
                    $0.dataStatus == YahooCandleSignalPipeline.preMarketPriceStatus ||
                    $0.dataStatus == YahooCandleSignalPipeline.volumeValidatedStatus ||
                        $0.dataStatus == YahooCandleSignalPipeline.delayedVolumeValidatedStatus
                }.map(\.symbol)
                let displayed = visibleSignals.filter { !$0.symbol.hasPrefix("LS:") && $0.isSavedWatch != true && !$0.isDisclosure }.map(\.symbol)
                let retained = displayed.appendingUnique(savedSignals)
                let discovered = try await marketScanner.scan(
                    enabledProviders: enabledProviders, retainedSymbols: retained)
                guard !Task.isCancelled else { return }
                verifiedEIXSymbols = await marketScanner.verifiedEIXSymbols()
                let identitiesChanged = marketCycle?.instrumentISINs != discovered.instrumentISINs
                if marketCycle == nil { marketCycle = discovered }
                let scan = await marketScanner.scanCandles(discovered,
                    enabled: enabledProviders.contains(.yahoo), prioritySymbol: chartSymbol.hasPrefix("LS:") ? nil : chartSymbol,
                    retainedSymbols: displayed.isEmpty ? savedSignals : displayed)
                guard !Task.isCancelled else { return }
                marketCycle = scan.cycle
                clearUnverifiedSelection()
                if scan.recordedSignal || scan.recheckedSignal || identitiesChanged || visibleSignals.count < 3 { await refreshSignals() }
                AppDiagnostics.shared.record(
                    .info, "Radar", "candidate-pool-ready",
                    "candidates=\(scan.cycle.candidates.count) checked=\(scan.cycle.progress.processed) usable=\(scan.cycle.progress.successful) tradingViewErrors=\(scan.cycle.tradingView.errors)"
                )
            } catch is CancellationError {
                return
            } catch {
                AppDiagnostics.shared.record(
                    .error, "Radar", "market-scan-failed",
                    "error=\(String(describing: type(of: error)))"
                )
            }
            do { try await Task.sleep(for: .seconds(15)) }
            catch { return }
        }
    }

    func refreshDisplayCurrency() async {
        guard scenePhase == .active else { return }
        currencyRates = await currencyService.cached()
        do { currencyRates = try await currencyService.latest() }
        catch { AppDiagnostics.shared.record(.warning, "ECB", "fx-rate-unavailable",
                                             "error=\(String(describing: type(of: error)))") }
    }

    func ensureAutomaticProvidersReady() async -> Bool {
        let issues = await MarketProviderStartupGate.shared.check(revision: providerConfigurationRevision)
        providerIssue = issues.first
        providerStartupReady = true
        if !issues.isEmpty {
            AppDiagnostics.shared.record(.warning, "Providers", "preflight-partial",
                "unavailable=\(issues.map { $0.provider.rawValue }.joined(separator: ",")) availableSourcesContinue=true")
        }
        return true
    }

    func retryProvider(_ provider: MarketProvider) {
        Task {
            await MarketProviderStartupGate.shared.invalidate()
            providerConfigurationRevision += 1
            providerIssue = nil
        }
    }

}
