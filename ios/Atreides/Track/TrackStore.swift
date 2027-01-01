import SwiftUI
import WebKit

/// Keeps the lists of the trackers in step with what is read here.
@MainActor
final class TrackStore: ObservableObject {
    @Published private(set) var accounts: [Int64: TrackAccount] = [:]
    @Published private(set) var busy = Set<Int64>()
    @Published var problem: String?
    @AppStorage("track_automatically") var isAutomatic = true

    let trackers: [any Tracker]
    private let library: LibraryStore
    private let page = LoginPage()
    private var work: Task<Void, Never>?
    private static let accountsKey = "track_accounts"
    /// Titles of which a tracker couldn't be told how far they were read.
    private static let waitingKey = "track_waiting"

    init(library: LibraryStore, trackers: [any Tracker] = [AniList(), MyAnimeList(), NovelList(), Hardcover()]) {
        self.library = library
        self.trackers = trackers
        if let data = UserDefaults.standard.data(forKey: Self.accountsKey) {
            accounts = (try? JSONDecoder().decode([Int64: TrackAccount].self, from: data)) ?? [:]
        }
    }

    func tracker(_ id: Int64) -> (any Tracker)? { trackers.first { $0.id == id } }
    func isLoggedIn(_ tracker: any Tracker) -> Bool { accounts[tracker.id] != nil }
    func trackers(for item: LibraryItem) -> [any Tracker] { trackers.filter { $0.types.contains(item.type) && isLoggedIn($0) } }

    // MARK: Logins

    private func set(_ account: TrackAccount?, _ tracker: any Tracker) {
        accounts[tracker.id] = account
        UserDefaults.standard.set(try? JSONEncoder().encode(accounts), forKey: Self.accountsKey)
    }

    func setAccount(_ account: TrackAccount, for tracker: any Tracker) { set(account, tracker) }

    func login(_ tracker: any Tracker) async {
        busy.insert(tracker.id)
        defer { busy.remove(tracker.id) }
        do {
            switch tracker {
            case let tracker as AniList:
                guard let answer = try await page.open(AniList.loginURL, scheme: AniList.scheme) else { return }
                try tracker.finish(answer)
            case let tracker as MyAnimeList:
                guard try await login(tracker.session, MyAnimeList.scheme) else { return }
            case let tracker as Hardcover:
                guard try await login(tracker.session, Hardcover.scheme) else { return }
            case let tracker as NovelList:
                let store = WKWebsiteDataStore.default().httpCookieStore
                let cookies = await store.allCookies().filter { $0.domain.hasSuffix("novellist.co") && NovelListSession.isSession($0) }
                guard await tracker.takeOver(cookies) else { return }
                set(try await tracker.account(), tracker)
                // A login that both the site and the app renew ends for the one that is late
                for cookie in cookies { await store.deleteCookie(cookie) }
                return
            default: return
            }
            set(try await tracker.account(), tracker)
        } catch {
            await tracker.logout()
            problem = error.localizedDescription
        }
    }

    private func login(_ session: OAuthSession, _ scheme: String) async throws -> Bool {
        let attempt = session.start()
        guard let answer = try await page.open(attempt.url, scheme: scheme) else { return false }
        try await session.finish(attempt, answer)
        return true
    }

    func logout(_ tracker: any Tracker) async {
        await tracker.logout()
        set(nil, tracker)
    }

    // MARK: Titles

    func tracks(of item: Int64) -> [Track] {
        library.attempt { try library.database.tracks(of: item).map { track(from: $0) } } ?? []
    }

    private func track(from row: TrackRow) -> Track {
        var track = row.track
        track.status = tracker(track.trackerId)?.status(row.status) ?? .reading
        return track
    }

    private func store(_ track: Track, _ tracker: any Tracker) throws {
        try library.database.save(TrackRow(track: track, status: tracker.code(of: track.status)))
        objectWillChange.send()
    }

    /// How far a title was read, as `tracker` counts it.
    private func progress(of item: LibraryItem, _ tracker: any Tracker, total: Int) -> Double {
        let chapters = library.chapters(of: item)
        if tracker.countsPages {
            guard let book = chapters.first else { return 0 }
            let pages = total > 0 ? total : item.pageCount ?? 0
            return Double((book.isRead ? TextProgress.maximum : book.lastPlace) * pages / TextProgress.maximum)
        }
        return chapters.filter(\.isRead).compactMap(\.number).max()?.rounded(.down) ?? 0
    }

    func bind(_ result: TrackResult, to item: LibraryItem, _ tracker: any Tracker) async throws {
        guard let account = accounts[tracker.id] else { return }
        let hasRead = item.readCount > 0 || (item.type == .book && item.lastPlace > 0)
        var track = Track(itemId: item.id, trackerId: tracker.id, remoteId: result.id, url: result.url, title: result.title, total: result.total)
        if let found = try await tracker.find(track, account: account) {
            track = found
            if hasRead, [.planned, .onHold, .dropped].contains(track.status) {
                track.status = .reading
                track = try await tracker.save(track, account: account)
            }
        } else {
            track.status = hasRead ? .reading : .planned
            track = try await tracker.add(track, account: account)
        }
        try store(track, tracker)
        try await bringUpToDate(track, item, tracker, account)
    }

    /// Tells the tracker how far the title was read, unless it knows more already.
    private func bringUpToDate(_ track: Track, _ item: LibraryItem, _ tracker: any Tracker, _ account: TrackAccount) async throws {
        guard progress(of: item, tracker, total: track.total) > track.progress else { return }
        guard var current = try await tracker.find(track, account: account) else { throw TrackProblem("\(tracker.name): \(track.title) is not on your list anymore") }
        let progress = progress(of: item, tracker, total: current.total)
        if progress > current.progress {
            Self.advance(&current, to: progress)
            current = try await tracker.save(current, account: account)
        }
        try store(current, tracker)
    }

    static func advance(_ track: inout Track, to progress: Double, now: Date = Date()) {
        track.progress = progress
        guard track.status != .completed else { return }
        track.startedAt = track.startedAt ?? now
        if track.total > 0, Int(progress) >= track.total {
            track.status = .completed
            track.finishedAt = now
        } else if track.status != .rereading {
            track.status = .reading
        }
    }

    private var waiting: Set<Int64> {
        get { Set(UserDefaults.standard.array(forKey: Self.waitingKey) as? [Int64] ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: Self.waitingKey) }
    }

    /// Call it when something was read, and when the app starts for what couldn't be told before.
    func wasRead(_ item: Int64? = nil) {
        guard isAutomatic else { return }
        if let item, !tracks(of: item).isEmpty { waiting.insert(item) }
        let before = work
        work = Task {
            await before?.value
            for id in waiting { await tell(id) }
        }
    }

    private func tell(_ id: Int64) async {
        guard let item = library.item(id) else {
            waiting.remove(id)
            return
        }
        var isDone = true
        for track in tracks(of: id) {
            guard let tracker = tracker(track.trackerId), let account = accounts[tracker.id] else { continue }
            do { try await bringUpToDate(track, item, tracker, account) } catch { isDone = false }
        }
        if isDone { waiting.remove(id) }
    }

    func save(_ track: Track) async {
        guard let tracker = tracker(track.trackerId), let account = accounts[tracker.id] else { return }
        busy.insert(tracker.id)
        defer { busy.remove(tracker.id) }
        do { try store(try await tracker.save(track, account: account), tracker) } catch { problem = error.localizedDescription }
    }

    func refresh(_ item: LibraryItem) async {
        for track in tracks(of: item.id) {
            guard let tracker = tracker(track.trackerId), let account = accounts[tracker.id] else { continue }
            do {
                if let found = try await tracker.find(track, account: account) { try store(found, tracker) }
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    func remove(_ track: Track, everywhere: Bool) async {
        do {
            if everywhere, let tracker = tracker(track.trackerId), let account = accounts[tracker.id] { try await tracker.delete(track, account: account) }
            try library.database.deleteTrack(track.id)
            objectWillChange.send()
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// A track with its status as the tracker calls it, which is how it is kept.
struct TrackRow: Equatable {
    var track: Track
    var status: Int64
}

extension LibraryDatabase {
    func tracks(of item: Int64) throws -> [TrackRow] {
        try database.rows("SELECT * FROM manga_track WHERE manga_id = ? ORDER BY tracker_id", item).map { row in
            TrackRow(track: Track(
                id: row.long("id") ?? 0, itemId: item, trackerId: row.long("tracker_id") ?? 0, remoteId: row.long("remote_id") ?? 0,
                url: row.text("remote_url") ?? "", libraryId: row.long("library_id"), title: row.text("title") ?? "",
                progress: row.double("last_chapter_read") ?? 0, total: row.int("total_chapters") ?? 0, score: row.double("score") ?? 0,
                startedAt: row.date("start_date"), finishedAt: row.date("finish_date"), isPrivate: row.bool("private")
            ), status: row.long("status") ?? 0)
        }
    }

    func save(_ row: TrackRow) throws {
        let track = row.track
        try database.run("""
        INSERT INTO manga_track(manga_id, tracker_id, remote_id, remote_url, library_id, title, last_chapter_read, total_chapters, status,
            score, start_date, finish_date, private) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(manga_id, tracker_id) DO UPDATE SET remote_id = excluded.remote_id, remote_url = excluded.remote_url,
            library_id = excluded.library_id, title = excluded.title, last_chapter_read = excluded.last_chapter_read,
            total_chapters = excluded.total_chapters, status = excluded.status, score = excluded.score,
            start_date = excluded.start_date, finish_date = excluded.finish_date, private = excluded.private
        """, track.itemId, track.trackerId, track.remoteId, track.url, track.libraryId, track.title, track.progress, track.total, row.status,
        track.score, track.startedAt, track.finishedAt, track.isPrivate)
    }

    func deleteTrack(_ id: Int64) throws { try database.run("DELETE FROM manga_track WHERE id = ?", id) }
}
