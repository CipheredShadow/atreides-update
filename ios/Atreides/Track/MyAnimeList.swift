import Foundation

final class MyAnimeList: Tracker {
    let id: Int64 = 1
    let name = "MyAnimeList"
    let types: Set<ContentType> = [.manga, .novel]
    let codes: [(status: TrackStatus, code: Int64)] = [(.reading, 1), (.completed, 2), (.onHold, 3), (.dropped, 4), (.planned, 6), (.rereading, 7)]

    private static let words: [TrackStatus: String] = [
        .reading: "reading", .completed: "completed", .onHold: "on_hold", .dropped: "dropped", .planned: "plan_to_read", .rereading: "reading",
    ]
    private static let base = "https://api.myanimelist.net/v2"
    static let scheme = "mihon"

    let session: OAuthSession

    init(secrets: Secrets = Keychain.shared, session: URLSession = URLSession(configuration: .ephemeral)) {
        // The registration of Mihon, which also decides where MyAnimeList sends the user back to
        self.session = OAuthSession(.init(
            service: "MyAnimeList", clientId: "c46c9e24640a64dad5be5ca7a1a53a0f", authorize: "https://myanimelist.net/v1/oauth2/authorize",
            token: "https://myanimelist.net/v1/oauth2/token", isPlain: true
        ), secrets: secrets, session: session)
    }

    func logout() async { await session.clear() }

    private func ask(_ request: URLRequest) async throws -> JSON {
        let (data, response) = try await session.data(for: request)
        if String(decoding: data, as: UTF8.self).contains("invalid_content") {
            throw TrackProblem("MyAnimeList hasn't approved this title yet, so it can't be added to a list.")
        }
        return try TrackRequest.check(name, data, response.statusCode)
    }

    func account() async throws -> TrackAccount {
        let user = try await ask(TrackRequest.json("\(Self.base)/users/@me"))
        guard let name = user["name"]?.string else { throw TrackProblem("MyAnimeList: no user for this login") }
        return TrackAccount(id: name, name: name)
    }

    func search(_ query: String, type: ContentType) async throws -> [TrackResult] {
        var parts = URLComponents(string: "\(Self.base)/manga")!
        // Longer ones are refused
        parts.queryItems = [
            .init(name: "q", value: String(query.prefix(64))), .init(name: "nsfw", value: "true"), .init(name: "limit", value: "50"),
            .init(name: "fields", value: "id,title,synopsis,num_chapters,main_picture,status,media_type,start_date"),
        ]
        let found = try await ask(TrackRequest.json(parts.string!))
        return (found["data"]?.items ?? []).compactMap { entry in
            guard let node = entry["node"], let id = node["id"]?.int, let title = node["title"]?.string else { return nil }
            let kind = node["media_type"]?.string ?? ""
            guard kind.contains("novel") == (type != .manga) else { return nil }
            let details: [String?] = [kind.replacingOccurrences(of: "_", with: " ").capitalized, node["status"]?.string?.replacingOccurrences(of: "_", with: " ").capitalized, node["start_date"]?.string]
            return TrackResult(
                id: Int64(id), title: title, url: "https://myanimelist.net/manga/\(id)",
                cover: node[path: "main_picture", "large"]?.string ?? node[path: "main_picture", "medium"]?.string,
                summary: node["synopsis"]?.string ?? "", details: details.compactMap { $0 }.joined(separator: " · "), total: node["num_chapters"]?.int ?? 0
            )
        }
    }

    func find(_ track: Track, account _: TrackAccount) async throws -> Track? {
        let found = try await ask(TrackRequest.json("\(Self.base)/manga/\(track.remoteId)?fields=num_chapters,my_list_status%7Bstart_date,finish_date%7D"))
        guard let entry = found["my_list_status"] else { return nil }
        var result = Self.read(entry, into: track)
        result.total = found["num_chapters"]?.int ?? track.total
        return result
    }

    private static func read(_ entry: JSON, into track: Track) -> Track {
        var track = track
        track.status = entry["is_rereading"] == .flag(true) ? .rereading : words.first { $0.value == entry["status"]?.string && $0.key != .rereading }?.key ?? .reading
        track.progress = entry["num_chapters_read"]?.double ?? 0
        track.score = entry["score"]?.double ?? 0
        track.startedAt = TrackDate.date(entry["start_date"]?.string)
        track.finishedAt = TrackDate.date(entry["finish_date"]?.string)
        return track
    }

    func add(_ track: Track, account: TrackAccount) async throws -> Track { try await save(track, account: account) }

    func save(_ track: Track, account _: TrackAccount) async throws -> Track {
        var request = try TrackRequest.json("\(Self.base)/manga/\(track.remoteId)/my_list_status", method: "PUT")
        request.setForm([
            "status": Self.words[track.status]!, "is_rereading": "\(track.status == .rereading)", "score": "\(Int(track.score))",
            "num_chapters_read": "\(Int(track.progress))", "start_date": TrackDate.text(track.startedAt) ?? "", "finish_date": TrackDate.text(track.finishedAt) ?? "",
        ])
        return Self.read(try await ask(request), into: track)
    }

    func delete(_ track: Track, account _: TrackAccount) async throws {
        let (data, response) = try await session.data(for: TrackRequest.json("\(Self.base)/manga/\(track.remoteId)/my_list_status", method: "DELETE"))
        if response.statusCode != 404 { _ = try TrackRequest.check(name, data, response.statusCode) }
    }

    func scores(_: TrackAccount) -> [(name: String, value: Double)] { (1...10).map { ("\($0)", Double($0)) } }
}
