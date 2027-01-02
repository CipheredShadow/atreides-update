// Adapted from https://github.com/tsundoku-otaku/tsundoku
// Copyright Tsundoku contributors, Apache-2.0

import Foundation

final class NovelList: Tracker {
    let id: Int64 = 102
    let name = "NovelList"
    let types: Set<ContentType> = [.novel]
    let codes: [(status: TrackStatus, code: Int64)] = [(.reading, 1), (.completed, 2), (.dropped, 3), (.planned, 4)]
    let hasDates = false

    static let loginURL = URL(string: "https://www.novellist.co/sign-in")!
    private static let base = "https://novellist-be-960019704910.asia-east1.run.app/api"
    private static let words: [TrackStatus: String] = [.reading: "IN_PROGRESS", .completed: "COMPLETED", .dropped: "DROPPED", .planned: "PLANNED"]

    private let login: NovelListSession
    private let session: URLSession

    init(secrets: Secrets = Keychain.shared, session: URLSession = URLSession(configuration: .ephemeral)) {
        login = NovelListSession(secrets: secrets, session: session)
        self.session = session
    }

    /// - Returns: whether the user is logged in on the site.
    func takeOver(_ cookies: [HTTPCookie]) async -> Bool { await login.takeOver(cookies) }
    func logout() async { await login.clear() }

    /// - Returns: nil if the site doesn't have it.
    private func ask(_ request: URLRequest) async throws -> JSON? {
        var request = request
        let token = try await login.token()
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        var (data, response) = try await session.data(for: request)
        if (response as? HTTPURLResponse)?.statusCode == 401 {
            request.setValue("Bearer \(try await login.token(rejected: token))", forHTTPHeaderField: "Authorization")
            (data, response) = try await session.data(for: request)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return status == 404 ? nil : try TrackRequest.check(name, data, status)
    }

    func account() async throws -> TrackAccount {
        let user = try await ask(TrackRequest.json("\(Self.base)/users/current"))
        guard let id = user?["user_id"]?.string else { throw TrackProblem("NovelList: no user for this login") }
        return TrackAccount(id: id, name: user?["username"]?.string ?? id)
    }

    func search(_ query: String, type _: ContentType) async throws -> [TrackResult] {
        let (data, response) = try await session.data(for: TrackRequest.json("\(Self.base)/novels/filter", method: "POST", body: ["title_search_query": query]))
        return try TrackRequest.check(name, data, (response as? HTTPURLResponse)?.statusCode ?? 0).items.compactMap { novel in
            guard let uuid = novel["id"]?.string, let id = Self.number(of: uuid) else { return nil }
            let title = novel["english_title"]?.string ?? ""
            let status = novel["status"]?.string ?? ""
            return TrackResult(
                id: id, title: title.isBlank ? novel["raw_title"]?.string ?? "" : title,
                // The site finds a novel by its name, and its API by the id after it
                url: "https://www.novellist.co/novels/\(novel["slug"]?.string ?? "")#\(uuid)", cover: novel["cover_image_link"]?.string,
                summary: novel["description"]?.string ?? "", details: [novel["language"]?.string, status.capitalized].compactMap { $0 }.joined(separator: " · "),
                // Reaching the newest chapter of a novel that goes on doesn't finish it
                total: status == "COMPLETED" ? novel["chapter_count"]?.int ?? 0 : 0
            )
        }
    }

    static func number(of uuid: String) -> Int64? {
        guard let bytes = UUID(uuidString: uuid)?.uuid else { return nil }
        let (high, low) = withUnsafeBytes(of: bytes) { ($0.loadUnaligned(as: UInt64.self).bigEndian, $0.loadUnaligned(fromByteOffset: 8, as: UInt64.self).bigEndian) }
        return Int64((high ^ low) & UInt64(Int64.max))
    }

    private func address(_ track: Track) -> String { "\(Self.base)/users/current/reading-list/\(track.url.split(separator: "#").last ?? "")" }

    private func entry(_ track: Track) async throws -> JSON? {
        let entry = try await ask(TrackRequest.json(address(track)))
        return entry?["status"]?.string == "UNKNOWN" ? nil : entry
    }

    func find(_ track: Track, account _: TrackAccount) async throws -> Track? {
        guard let entry = try await entry(track) else { return nil }
        var found = track
        found.status = Self.words.first { $0.value == entry["status"]?.string }?.key ?? .reading
        found.progress = entry["chapter_count"]?.double ?? 0
        found.score = entry["rating"]?.double ?? 0
        return found
    }

    func add(_ track: Track, account: TrackAccount) async throws -> Track { try await save(track, account: account) }

    func save(_ track: Track, account _: TrackAccount) async throws -> Track {
        // The parts that aren't tracked here have to be sent back
        let current = try await entry(track)
        let rating = track.score >= 1 ? track.score : current?["rating"]?.double
        _ = try await ask(TrackRequest.json(address(track), method: "PUT", body: [
            "status": Self.words[track.status] ?? "IN_PROGRESS", "chapter_count": Int(track.progress),
            "rating": rating as Any? ?? NSNull(), "note": current?["note"]?.string as Any? ?? NSNull(),
        ]))
        return track
    }

    func delete(_ track: Track, account _: TrackAccount) async throws { _ = try await ask(TrackRequest.json(address(track), method: "DELETE")) }

    func scores(_: TrackAccount) -> [(name: String, value: Double)] { (1...10).map { ("\($0)", Double($0)) } }
}

/// The login the user made on the site, taken over from its cookies and renewed the way the site does.
actor NovelListSession {
    private struct Tokens: Codable {
        let access_token: String
        let refresh_token: String
        let expires_at: Double
    }

    // Names the site to its login service and is in every page it serves, so it isn't a secret
    private static let siteKey = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9."
        + "eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Inlpb25yc3VsdnZwZm16bWJtYW1pIiwicm9sZSI6ImFub24i"
        + "LCJpYXQiOjE3MTk5ODg0MTMsImV4cCI6MjAzNTU2NDQxM30."
        + "EW3C9NhuFu6TvZuYJ8B29HqeW35hH3BujR0sGRa9Ej0"
    private static let service = "NovelList"

    private let secrets: Secrets
    private let session: URLSession
    private var renewal: Task<Tokens, Error>?

    init(secrets: Secrets, session: URLSession) {
        self.secrets = secrets
        self.session = session
    }

    static func isSession(_ cookie: HTTPCookie) -> Bool { cookie.name.range(of: #"^novellist(\.\d+)?$"#, options: .regularExpression) != nil }

    /// The session is split over several cookies when it's too long for one.
    func takeOver(_ cookies: [HTTPCookie]) -> Bool {
        let parts = cookies.filter(Self.isSession)
        let value = parts.first { $0.name == "novellist" }?.value
            ?? parts.sorted { Int($0.name.dropFirst(10)) ?? 0 < Int($1.name.dropFirst(10)) ?? 0 }.map(\.value).joined()
        var text = value.removingPercentEncoding ?? value
        if value.hasPrefix("base64-") {
            var encoded = value.dropFirst(7).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            while encoded.count % 4 != 0 { encoded += "=" }
            text = Data(base64Encoded: encoded).map { String(decoding: $0, as: UTF8.self) } ?? ""
        }
        guard let tokens = try? JSONDecoder().decode(Tokens.self, from: Data(text.utf8)) else { return false }
        store(tokens)
        return true
    }

    func clear() { secrets.write(nil, Self.service) }
    private func store(_ tokens: Tokens) { secrets.write(try? JSONEncoder().encode(tokens), Self.service) }

    func token(rejected: String? = nil) async throws -> String {
        if let renewal { return try await renewal.value.access_token }
        guard let tokens = secrets.read(Self.service).flatMap({ try? JSONDecoder().decode(Tokens.self, from: $0) }) else {
            throw LoginProblem("NovelList: log in again in Settings.")
        }
        if tokens.access_token != rejected, tokens.expires_at > Date().timeIntervalSince1970 + 300 { return tokens.access_token }
        // Sending a used refresh token a second time can end the whole login, so there is only ever one renewal
        let renewal = Task {
            var request = try TrackRequest.json("https://yionrsulvvpfmzmbmami.supabase.co/auth/v1/token?grant_type=refresh_token", method: "POST", body: ["refresh_token": tokens.refresh_token])
            request.setValue(Self.siteKey, forHTTPHeaderField: "apikey")
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                guard [400, 401, 403].contains(status) else { throw LoginProblem("NovelList: the login could not be renewed (\(status)).") }
                clear()
                throw LoginProblem("NovelList: log in again in Settings.")
            }
            let renewed = try JSONDecoder().decode(Tokens.self, from: data)
            store(renewed)
            return renewed
        }
        self.renewal = renewal
        defer { self.renewal = nil }
        return try await renewal.value.access_token
    }
}
