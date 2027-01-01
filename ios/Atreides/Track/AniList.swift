import Foundation

final class AniList: Tracker {
    let id: Int64 = 2
    let name = "AniList"
    let types: Set<ContentType> = [.manga, .novel]
    let codes: [(status: TrackStatus, code: Int64)] = [(.reading, 1), (.completed, 2), (.onHold, 3), (.dropped, 4), (.planned, 5), (.rereading, 6)]

    /// The registration of Mihon, which also decides where AniList sends the user back to.
    static let loginURL = URL(string: "https://anilist.co/api/v2/oauth/authorize?client_id=16329&response_type=token")!
    static let scheme = "mihon"

    private static let words: [TrackStatus: String] = [
        .reading: "CURRENT", .completed: "COMPLETED", .onHold: "PAUSED", .dropped: "DROPPED", .planned: "PLANNING", .rereading: "REPEATING",
    ]
    private static let media = """
    { id title { userPreferred } coverImage { large } format status chapters description startDate { year }
      staff { edges { role node { name { userPreferred } } } } }
    """

    private let secrets: Secrets
    private let session: URLSession

    init(secrets: Secrets = Keychain.shared, session: URLSession = URLSession(configuration: .ephemeral)) {
        self.secrets = secrets
        self.session = session
    }

    /// AniList gives its token behind the # of the address, and it lasts for a year.
    func finish(_ answer: URL) throws {
        var parts = URLComponents()
        parts.percentEncodedQuery = answer.fragment(percentEncoded: true)
        guard let token = parts.queryItems?.first(where: { $0.name == "access_token" })?.value else { throw LoginProblem("AniList: the login was not completed.") }
        secrets.write(Data(token.utf8), name)
    }

    func logout() async { secrets.write(nil, name) }

    private func ask(_ query: String, _ variables: [String: Any]) async throws -> JSON {
        guard let token = secrets.read(name) else { throw LoginProblem("AniList: log in again in Settings.") }
        var request = try TrackRequest.json("https://graphql.anilist.co", method: "POST", body: ["query": query, "variables": variables])
        request.setValue("Bearer \(String(decoding: token, as: UTF8.self))", forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        return try TrackRequest.check(name, data, (response as? HTTPURLResponse)?.statusCode ?? 0)["data"] ?? .null
    }

    func account() async throws -> TrackAccount {
        let viewer = try await ask("query { Viewer { id name mediaListOptions { scoreFormat } } }", [:])["Viewer"]
        guard let id = viewer?["id"]?.int, let name = viewer?["name"]?.string else { throw TrackProblem("AniList: no user for this login") }
        return TrackAccount(id: "\(id)", name: name, format: viewer?[path: "mediaListOptions", "scoreFormat"]?.string)
    }

    func search(_ query: String, type: ContentType) async throws -> [TrackResult] {
        let format = type == .manga ? "format_not_in: [NOVEL]" : "format_in: [NOVEL]"
        let data = try await ask("query($search: String!) { Page(perPage: 50) { media(search: $search, type: MANGA, \(format)) \(Self.media) } }", ["search": query])
        return (data[path: "Page", "media"]?.items ?? []).compactMap { media in
            guard let id = media["id"]?.int, let title = media[path: "title", "userPreferred"]?.string else { return nil }
            let details = [
                media["format"]?.string?.replacingOccurrences(of: "_", with: " ").capitalized, media["status"]?.string?.replacingOccurrences(of: "_", with: " ").capitalized,
                media[path: "startDate", "year"]?.int.map { "\($0)" },
            ]
            return TrackResult(
                id: Int64(id), title: title, url: "https://anilist.co/manga/\(id)", cover: media[path: "coverImage", "large"]?.string,
                summary: media["description"]?.string?.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression) ?? "",
                details: details.compactMap { $0 }.joined(separator: " · "), total: media["chapters"]?.int ?? 0
            )
        }
    }

    func find(_ track: Track, account: TrackAccount) async throws -> Track? {
        let data = try await ask("""
        query($user: Int!, $id: Int!) { Page { mediaList(userId: $user, type: MANGA, mediaId: $id) {
          id status scoreRaw: score(format: POINT_100) progress private
          startedAt { year month day } completedAt { year month day } media { chapters title { userPreferred } } } } }
        """, ["user": Int(account.id) ?? 0, "id": track.remoteId])
        guard let entry = data[path: "Page", "mediaList"]?.items.first else { return nil }
        var found = track
        found.libraryId = entry["id"]?.int.map(Int64.init)
        found.status = Self.words.first { $0.value == entry["status"]?.string }?.key ?? .reading
        found.score = entry["scoreRaw"]?.double ?? 0
        found.progress = entry["progress"]?.double ?? 0
        found.isPrivate = entry["private"] == .flag(true)
        found.startedAt = Self.date(entry["startedAt"])
        found.finishedAt = Self.date(entry["completedAt"])
        found.total = entry[path: "media", "chapters"]?.int ?? 0
        found.title = entry[path: "media", "title", "userPreferred"]?.string ?? track.title
        return found
    }

    private static func date(_ value: JSON?) -> Date? {
        guard let year = value?["year"]?.int else { return nil }
        return Calendar.current.date(from: DateComponents(year: year, month: value?["month"]?.int ?? 1, day: value?["day"]?.int ?? 1))
    }

    private static func fuzzy(_ date: Date?) -> [String: Any] {
        guard let date else { return ["year": NSNull(), "month": NSNull(), "day": NSNull()] }
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return ["year": parts.year!, "month": parts.month!, "day": parts.day!]
    }

    func add(_ track: Track, account _: TrackAccount) async throws -> Track {
        let data = try await ask("""
        mutation($id: Int!, $progress: Int!, $status: MediaListStatus!, $private: Boolean!) {
          SaveMediaListEntry(mediaId: $id, progress: $progress, status: $status, private: $private) { id } }
        """, ["id": track.remoteId, "progress": Int(track.progress), "status": Self.words[track.status]!, "private": track.isPrivate])
        var added = track
        added.libraryId = data[path: "SaveMediaListEntry", "id"]?.int.map(Int64.init)
        return added
    }

    func save(_ track: Track, account: TrackAccount) async throws -> Track {
        var saved = track
        if saved.libraryId == nil { saved.libraryId = try await find(track, account: account)?.libraryId }
        guard let entry = saved.libraryId else { throw TrackProblem("AniList: \(track.title) is not on your list") }
        _ = try await ask("""
        mutation($id: Int!, $progress: Int!, $status: MediaListStatus!, $private: Boolean!, $score: Int!, $start: FuzzyDateInput!, $end: FuzzyDateInput!) {
          SaveMediaListEntry(id: $id, progress: $progress, status: $status, private: $private, scoreRaw: $score, startedAt: $start, completedAt: $end) { id } }
        """, [
            "id": entry, "progress": Int(track.progress), "status": Self.words[track.status]!, "private": track.isPrivate,
            "score": Int(track.score), "start": Self.fuzzy(track.startedAt), "end": Self.fuzzy(track.finishedAt),
        ])
        return saved
    }

    func delete(_ track: Track, account: TrackAccount) async throws {
        guard let entry = try await find(track, account: account)?.libraryId else { return }
        _ = try await ask("mutation($id: Int!) { DeleteMediaListEntry(id: $id) { deleted } }", ["id": entry])
    }

    /// Scores are kept out of 100, whatever way the user gives them.
    func scores(_ account: TrackAccount) -> [(name: String, value: Double)] {
        switch account.format {
        case "POINT_100": (1...100).map { ("\($0)", Double($0)) }
        case "POINT_5": (1...5).map { ("\($0) ★", Double($0 * 20 - 10)) }
        case "POINT_3": [("😦", 35), ("😐", 60), ("😊", 85)]
        case "POINT_10_DECIMAL": (1...100).map { ((Double($0) / 10).formatted(), Double($0)) }
        default: (1...10).map { ("\($0)", Double($0 * 10)) }
        }
    }
}
