import Foundation

enum InsiderFeed {
    static func fetch(side: InsiderSide, since: Date, now: Date) async throws -> [InsiderTrade] {
        let data = try await load(URLRequest(url: side.url))
        let html = String(decoding: data, as: UTF8.self)
        let first = try InsiderTrade.parse(html, side: side, now: now)
        var client: Client?
        return try await collect(first: first, since: since) { cursor, limit in
            if client == nil { client = try await Client(html: html) }
            guard let client else { throw URLError(.cannotParseResponse) }
            let request = try client.request(side: side, cursor: cursor, limit: limit)
            let data = try await load(request)
            return try InsiderTrade.parsePage(data, side: side, now: now)
        }
    }

    static func collect(first: [InsiderTrade], since: Date,
                        next: (Date, Int) async throws -> [InsiderTrade]) async throws -> [InsiderTrade] {
        var page = first
        var limit = 20
        var boundary: Date?
        var seen = Set<String>()
        var result = [InsiderTrade]()
        while let last = page.last {
            try Task.checkCancellation()
            guard zip(page, page.dropFirst()).allSatisfy({ $0.filed >= $1.filed }),
                  boundary.map({ last.filed <= $0 }) ?? true else { throw URLError(.cannotParseResponse) }
            let previousCount = seen.count
            result.append(contentsOf: page.filter { seen.insert($0.id).inserted })
            guard page.count < 20 || seen.count > previousCount else { throw URLError(.cannotParseResponse) }
            if page.count < limit || last.filed < since { break }
            // The cursor is exclusive. Repeat the boundary instant to include tied filings.
            // If every row has that timestamp, a larger page is required to make progress.
            limit = page.first?.filed == last.filed ? limit + 20 : 20
            boundary = last.filed
            page = try await next(last.filed.addingTimeInterval(0.001), limit)
        }
        return result
    }

    private static func load(_ request: URLRequest) async throws -> Data {
        var request = request
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 25
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              response.url?.host == request.url?.host, data.count < 2_000_000 else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    private struct Client {
        let endpoint: URL
        let publicKey: String

        // Read the site's public client configuration without executing JavaScript.
        init(html: String) async throws {
            guard let asset = html.firstMatch(of: #/\/assets\/client-[A-Za-z0-9_-]+\.js/#),
                  let url = URL(string: "https://insiderhawk.com" + asset.0)
            else { throw URLError(.cannotParseResponse) }
            let script = String(decoding: try await load(URLRequest(url: url)), as: UTF8.self)
            guard let config = script.firstMatch(of: #/`(https:\/\/[a-z0-9]+\.supabase\.co)`,`([A-Za-z0-9._-]+)`/#),
                  let endpoint = URL(string: config.1 + "/rest/v1/rpc/get_insider_filing_feed")
            else { throw URLError(.cannotParseResponse) }
            self.endpoint = endpoint
            publicKey = String(config.2)
        }

        func request(side: InsiderSide, cursor: Date, limit: Int) throws -> URLRequest {
            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.setValue(publicKey, forHTTPHeaderField: "apikey")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "p_type": side.rawValue, "p_min_value": 0, "p_role": "all",
                "p_market_cap_min": NSNull(), "p_market_cap_max": NSNull(),
                "p_cursor": cursor.ISO8601Format(Date.ISO8601FormatStyle(includingFractionalSeconds: true)),
                "p_limit": limit
            ] as [String: Any])
            return request
        }
    }
}
