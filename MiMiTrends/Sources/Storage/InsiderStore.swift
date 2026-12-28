import Foundation
import SQLite3

// Confined to InsiderMonitor. Session checkpoints advance only after a successful commit.
final class InsiderStore {
    private let db: OpaquePointer
    private var checkpoints = [InsiderSide: Date]()
    enum Failure: Error { case database }

    init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open(url.path, &handle) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw Failure.database
        }
        db = handle
        try run("CREATE TABLE IF NOT EXISTS trades(id TEXT PRIMARY KEY, filed REAL, payload TEXT, hidden INTEGER DEFAULT 0)")
    }

    deinit { sqlite3_close(db) }

    private func run(_ sql: String, _ values: [String] = [], row: (String) throws -> Void = { _ in }) throws {
        var query: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK else { throw Failure.database }
        defer { sqlite3_finalize(query) }
        for (index, value) in values.enumerated() {
            guard sqlite3_bind_text(query, Int32(index + 1), value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK
            else { throw Failure.database }
        }
        while true {
            switch sqlite3_step(query) {
            case SQLITE_ROW:
                guard let text = sqlite3_column_text(query, 0) else { throw Failure.database }
                try row(String(cString: text))
            case SQLITE_DONE: return
            default: throw Failure.database
            }
        }
    }

    func visible(now: Date) throws -> [InsiderTrade] {
        let cutoff = String(now.timeIntervalSince1970 - 86400)
        try run("DELETE FROM trades WHERE filed < ?", [cutoff])
        var result = [InsiderTrade]()
        try run("SELECT payload FROM trades WHERE hidden=0 ORDER BY filed DESC, id") {
            result.append(try JSONDecoder().decode(InsiderTrade.self, from: Data($0.utf8)))
        }
        return result
    }

    func hide(_ ids: [String]) throws {
        try transaction {
            for id in ids { try run("UPDATE trades SET hidden=1 WHERE id=?", [id]) }
        }
    }

    private func transaction(_ work: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do {
            try work()
            try run("COMMIT")
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }

    func cutoff(side: InsiderSide, now: Date) -> Date {
        max(now.addingTimeInterval(-86400), checkpoints[side] ?? .distantPast)
    }

    func ingest(_ rows: [InsiderTrade], side: InsiderSide, now: Date) throws {
        let day = now.addingTimeInterval(-86400)
        // Reconcile overlapping snapshots too, including late arrivals and corrected values.
        try transaction {
            for var trade in rows where trade.side == side && trade.filed >= day && trade.filed <= now {
                var old: InsiderTrade?
                try run("SELECT payload FROM trades WHERE id=?", [trade.id]) {
                    old = try JSONDecoder().decode(InsiderTrade.self, from: Data($0.utf8))
                }
                if let old {
                    trade.firstSeen = old.firstSeen
                    trade.cik = trade.cik ?? old.cik
                    if old == trade { continue }
                }
                let payload = String(decoding: try JSONEncoder().encode(trade), as: UTF8.self)
                try run("""
                    INSERT INTO trades(id,filed,payload) VALUES(?,?,?)
                    ON CONFLICT(id) DO UPDATE SET filed=excluded.filed,payload=excluded.payload
                    """, [trade.id, String(trade.filed.timeIntervalSince1970), payload])
            }
        }
        checkpoints[side] = now
    }
}
