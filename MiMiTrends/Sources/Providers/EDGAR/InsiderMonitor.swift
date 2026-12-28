import Foundation
import Observation

@MainActor @Observable
final class InsiderMonitor {
    static let shared = InsiderMonitor()
    static let preference = "radar.insiderHawk.enabled"
    private let worker = InsiderWorker()
    private(set) var trades = [InsiderTrade]()
    private(set) var status = "Waiting for first check"
    private var next = Date.distantPast
    private var revision = 0

    func run(enabled: Bool, active: Bool) async {
        guard enabled else {
            trades = []
            next = .distantPast
            return
        }
        guard active else { return }
        while !Task.isCancelled {
            do {
                try await reload()
                if next <= .now {
                    let started = Date.now
                    status = "Checking purchases and sales…"
                    let issues = try await worker.poll(now: started)
                    try Task.checkCancellation()
                    next = started.addingTimeInterval(1800)
                    status = "Checked \(started.formatted())" + issues.map { " · " + $0 }.joined()
                    try await reload()
                }
                let expiry = trades.last?.filed.addingTimeInterval(86401) ?? next
                try await Task.sleep(for: .seconds(max(1, min(next, expiry).timeIntervalSinceNow)))
            } catch {
                guard !Task.isCancelled else { return }
                status = "Local storage unavailable. Retrying in 30 minutes."
                AppDiagnostics.shared.record(.error, "InsiderHawk", "storage", error.localizedDescription)
                try? await Task.sleep(for: .seconds(1800))
            }
        }
    }

    private func reload() async throws {
        revision += 1
        let token = revision
        let rows = try await worker.visible()
        try Task.checkCancellation()
        if token == revision { trades = rows }
    }

    func hide(_ rows: [InsiderTrade]) {
        let ids = Set(rows.map(\.id))
        revision += 1
        trades.removeAll { ids.contains($0.id) }
        Task {
            do { try await worker.hide(Array(ids)) }
            catch { status = "Could not save hidden trades" }
        }
    }
}

private actor InsiderWorker {
    private var store: InsiderStore?
    private func database() throws -> InsiderStore {
        if let store { return store }
        let url = try AppDataDirectory.applicationSupport().appendingPathComponent("insider.sqlite")
        let opened = try InsiderStore(url: url)
        store = opened
        return opened
    }

    func visible() throws -> [InsiderTrade] { try database().visible(now: .now) }
    func hide(_ ids: [String]) throws { try database().hide(ids) }

    func poll(now: Date) async throws -> [String] {
        var issues = [String]()
        for side in InsiderSide.allCases {
            do {
                try Task.checkCancellation()
                let cutoff = try database().cutoff(side: side, now: now)
                var rows = try await InsiderFeed.fetch(side: side, since: cutoff, now: now)
                if rows.contains(where: { $0.filed >= now.addingTimeInterval(-86400) }) {
                    let issuers = try? await TradingPlanService.shared.issuerIDs(now: now)
                    for index in rows.indices { rows[index].cik = issuers?[rows[index].symbol] }
                }
                try Task.checkCancellation()
                try database().ingest(rows, side: side, now: now)
                AppDiagnostics.shared.record(.info, "InsiderHawk", side.rawValue, "rows=\(rows.count)")
            } catch {
                try Task.checkCancellation()
                issues.append("\(side.rawValue.capitalized)s failed")
                AppDiagnostics.shared.record(.warning, "InsiderHawk", side.rawValue, error.localizedDescription)
            }
        }
        return issues
    }
}
