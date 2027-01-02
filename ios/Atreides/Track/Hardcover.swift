import Foundation

/// Tracks books by the page the user is on.
final class Hardcover: Tracker {
    let id: Int64 = 101
    let name = "Hardcover"
    let types: Set<ContentType> = [.book]
    let codes: [(status: TrackStatus, code: Int64)] = [(.reading, 2), (.completed, 3), (.onHold, 4), (.dropped, 5), (.planned, 1)]
    let countsPages = true
    static let scheme = "folivai"

    let session: OAuthSession

    init(secrets: Secrets = Keychain.shared, session: URLSession = URLSession(configuration: .ephemeral)) {
        self.session = OAuthSession(.init(
            service: "Hardcover", clientId: "1ad1885d-f603-4c2c-83d4-af82e2d7f743", redirect: "folivai://hardcover-auth",
            authorize: "https://hardcover.app/oauth2/authorize", token: "https://api.hardcover.app/oauth2/token",
            scope: "read:me:content read:library write:library read:catalog", issuer: "https://api.hardcover.app"
        ), secrets: secrets, session: session)
    }

    func logout() async { await session.clear() }

    private func ask(_ query: String, _ variables: [String: Any] = [:]) async throws -> JSON {
        let request = try TrackRequest.json("https://api.hardcover.app/v1/graphql", method: "POST", body: ["query": query, "variables": variables])
        let (data, response) = try await session.data(for: request)
        return try TrackRequest.check(name, data, response.statusCode)["data"] ?? .null
    }

    private func change(_ field: String, _ query: String, _ variables: [String: Any]) async throws {
        let result = try await ask(query, variables)[field]
        if let error = result?["error"]?.string { throw TrackProblem("Hardcover: \(error)") }
        guard result?["id"]?.int != nil else { throw TrackProblem("Hardcover: nothing was changed") }
    }

    func account() async throws -> TrackAccount {
        let user = try await ask("query { me { id username } }")["me"]?.items.first
        guard let id = user?["id"]?.int else { throw TrackProblem("Hardcover: no user for this login") }
        return TrackAccount(id: "\(id)", name: user?["username"]?.string ?? "\(id)")
    }

    func search(_ query: String, type _: ContentType) async throws -> [TrackResult] {
        let found = try await ask("query($query: String!) { search(query: $query, query_type: \"Book\", per_page: 25, page: 1) { error ids } }", ["query": query])["search"]
        if let error = found?["error"]?.string { throw TrackProblem("Hardcover: \(error)") }
        let ids = (found?["ids"]?.items ?? []).compactMap(\.int)
        guard !ids.isEmpty else { return [] }
        let books = try await ask("""
        query($ids: [Int!]!) { books(where: { id: { _in: $ids } }) {
          id title slug pages description release_year image { url } contributions { contribution author { name } } } }
        """, ["ids": ids])["books"]?.items ?? []
        let results = books.compactMap { book -> TrackResult? in
            guard let id = book["id"]?.int else { return nil }
            // Translators, narrators and such have what they did written with their name
            let authors = (book["contributions"]?.items ?? []).filter { ["", "Author"].contains($0["contribution"]?.string ?? "") }.compactMap { $0[path: "author", "name"]?.string }
            return TrackResult(
                id: Int64(id), title: book["title"]?.string ?? "", url: "https://hardcover.app/books/\(book["slug"]?.string ?? "\(id)")",
                cover: book[path: "image", "url"]?.string, summary: book["description"]?.string ?? "",
                details: (authors + [book["release_year"]?.int.map { "\($0)" }].compactMap { $0 }).joined(separator: " · "), total: book["pages"]?.int ?? 0
            )
        }
        return ids.compactMap { id in results.first { $0.id == Int64(id) } }
    }

    private struct Book {
        let id: Int
        let rating: Double?
        let read: JSON?
        let track: Track
    }

    private func book(_ track: Track) async throws -> Book? {
        let data = try await ask("""
        query($id: Int!) { me { user_books(where: { book_id: { _eq: $id } }, limit: 1) {
          id status_id rating edition { pages } book { title slug pages }
          user_book_reads(order_by: [{ id: desc }], limit: 1) { id progress_pages started_at finished_at edition { pages } } } } }
        """, ["id": track.remoteId])
        guard let book = data["me"]?.items.first?["user_books"]?.items.first, let id = book["id"]?.int else { return nil }
        let read = book["user_book_reads"]?.items.first
        // The edition the user reads can have another number of pages than the one that was searched for
        let pages = [read?[path: "edition", "pages"], book[path: "edition", "pages"], book[path: "book", "pages"]].compactMap { $0?.int }.first { $0 > 0 }
        var found = track
        found.libraryId = Int64(id)
        found.status = status(Int64(book["status_id"]?.int ?? 2))
        found.score = book["rating"]?.double ?? 0
        found.progress = switch found.status {
        case .planned: 0
        case .completed: Double(pages ?? read?["progress_pages"]?.int ?? 0)
        default: read?["progress_pages"]?.double ?? 0
        }
        found.startedAt = TrackDate.date(read?["started_at"]?.string)
        found.finishedAt = TrackDate.date(read?["finished_at"]?.string)
        found.title = book[path: "book", "title"]?.string ?? track.title
        found.total = pages ?? track.total
        if let slug = book[path: "book", "slug"]?.string { found.url = "https://hardcover.app/books/\(slug)" }
        return Book(id: id, rating: book["rating"]?.double, read: read, track: found)
    }

    func find(_ track: Track, account _: TrackAccount) async throws -> Track? { try await book(track)?.track }

    func add(_ track: Track, account _: TrackAccount) async throws -> Track {
        try await change("insert_user_book", "mutation($book: Int!, $status: Int!) { insert_user_book(object: { book_id: $book, status_id: $status }) { id error } }",
                         ["book": track.remoteId, "status": code(of: track.status)])
        return try await book(track)?.track ?? track
    }

    func save(_ track: Track, account _: TrackAccount) async throws -> Track {
        guard var book = try await book(track) else { throw TrackProblem("Hardcover: \(track.title) is not in your library") }
        var track = track
        let rating = track.score > 0 ? track.score : nil
        let isStatusNew = book.track.status != track.status
        if isStatusNew || book.rating != rating {
            try await change("update_user_book", "mutation($id: Int!, $status: Int!, $rating: numeric) { update_user_book(id: $id, object: { status_id: $status, rating: $rating }) { id error } }",
                             ["id": book.id, "status": code(of: track.status), "rating": rating as Any? ?? NSNull()])
        }
        if isStatusNew, let changed = try await self.book(track) {
            // Hardcover starts and ends reads along with the status, and dates them
            book = changed
            track.startedAt = track.startedAt ?? changed.track.startedAt
            track.finishedAt = track.finishedAt ?? changed.track.finishedAt
        }
        try await saveRead(track, book)
        track.libraryId = Int64(book.id)
        return track
    }

    private func saveRead(_ track: Track, _ book: Book) async throws {
        let started = TrackDate.text(track.startedAt)
        // A read with an end is over, whatever the status is
        let finished = track.status == .completed ? TrackDate.text(track.finishedAt) : nil
        let values: [String: Any] = ["pages": Int(track.progress), "start": started as Any? ?? NSNull(), "end": finished as Any? ?? NSNull()]
        if let read = book.read, let id = read["id"]?.int, read["finished_at"]?.string == nil || track.status == .completed {
            if read["progress_pages"]?.int == Int(track.progress), read["started_at"]?.string == started, read["finished_at"]?.string == finished { return }
            try await change("update_user_book_read", """
            mutation($id: Int!, $pages: Int!, $start: date, $end: date) {
              update_user_book_read(id: $id, object: { progress_pages: $pages, started_at: $start, finished_at: $end }) { id error } }
            """, values.merging(["id": id]) { first, _ in first })
        } else if track.status != .planned, track.progress > 0 || started != nil {
            try await change("insert_user_book_read", """
            mutation($id: Int!, $pages: Int!, $start: date, $end: date) {
              insert_user_book_read(user_book_id: $id, user_book_read: { progress_pages: $pages, started_at: $start, finished_at: $end }) { id error } }
            """, values.merging(["id": book.id]) { first, _ in first })
        }
    }

    func delete(_ track: Track, account _: TrackAccount) async throws {
        guard let book = try await book(track) else { return }
        try await change("delete_user_book", "mutation($id: Int!) { delete_user_book(id: $id) { id } }", ["id": book.id])
    }

    func scores(_: TrackAccount) -> [(name: String, value: Double)] { (1...10).map { ((Double($0) / 2).formatted(), Double($0) / 2) } }
}
