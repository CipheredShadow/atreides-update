import XCTest
@testable import Atreides

final class MemorySecrets: Secrets, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Data] = [:]
    func read(_ name: String) -> Data? { lock.withLock { values[name] } }
    func write(_ data: Data?, _ name: String) { lock.withLock { values[name] = data } }
}

extension URLRequest {
    /// The body, which is a stream by the time a protocol sees it.
    var sentBody: Data {
        if let httpBody { return httpBody }
        guard let stream = httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(buffer, count: count) }
        return data
    }

    var sentJSON: JSON { (try? JSONDecoder().decode(JSON.self, from: sentBody)) ?? .null }
}

final class TrackTests: XCTestCase {
    private let account = TrackAccount(id: "7", name: "reader", format: "POINT_10")
    private let track = Track(itemId: 1, trackerId: 0, remoteId: 5, url: "https://x#6f9619ff-8b86-d011-b42d-00c04fc964ff", title: "T", progress: 3, status: .reading, score: 4)

    private func session() -> URLSession { URLSession(configuration: StubProtocol.configuration) }

    private func secrets(_ name: String, expiresIn: Double = 9999) -> MemorySecrets {
        let secrets = MemorySecrets()
        secrets.write(try? JSONEncoder().encode(OAuthSession.Tokens(access: "old", refresh: "r1", expiresAt: Date().addingTimeInterval(expiresIn))), name)
        return secrets
    }

    func testRenewsATokenOnceForAllRequests() async throws {
        let count = Counter()
        StubProtocol.answer = { request in
            if request.url?.path == "/token" {
                count.add()
                XCTAssertTrue(String(decoding: request.sentBody, as: UTF8.self).contains("refresh_token=r1"))
                return (200, [:], Data(#"{"access_token":"new","expires_in":3600}"#.utf8))
            }
            return (request.value(forHTTPHeaderField: "Authorization") == "Bearer new" ? 200 : 401, [:], Data("{}".utf8))
        }
        let oauth = OAuthSession(.init(service: "S", clientId: "c", authorize: "https://a.example/a", token: "https://a.example/token"), secrets: secrets("S", expiresIn: 10), session: session())
        async let first = oauth.data(for: URLRequest(url: URL(string: "https://a.example/1")!))
        async let second = oauth.data(for: URLRequest(url: URL(string: "https://a.example/2")!))
        let statuses = try await [first.1.statusCode, second.1.statusCode]
        XCTAssertEqual(statuses, [200, 200])
        XCTAssertEqual(count.value, 1)
    }

    func testOnlyTakesAnswersToItsOwnLogin() async throws {
        StubProtocol.answer = { _ in (200, [:], Data(#"{"access_token":"a"}"#.utf8)) }
        let oauth = OAuthSession(.init(service: "S", clientId: "c", redirect: "x://y", authorize: "https://a.example/a", token: "https://a.example/token"), secrets: MemorySecrets(), session: session())
        let attempt = oauth.start()
        XCTAssertTrue(attempt.url.absoluteString.contains("code_challenge_method=S256"))
        XCTAssertFalse(attempt.url.absoluteString.contains(attempt.verifier))
        do {
            try await oauth.finish(attempt, URL(string: "x://y?code=1&state=other")!)
            XCTFail("It has another state")
        } catch {}
        try await oauth.finish(attempt, URL(string: "x://y?code=1&state=\(attempt.state)")!)
        let token = try await oauth.token()
        XCTAssertEqual(token, "a")
    }

    func testAniList() async throws {
        let sent = Sent()
        StubProtocol.answer = { request in
            sent.add(request.sentJSON)
            if request.sentJSON["query"]?.string?.contains("mediaList(") == true {
                return (200, [:], Data(#"{"data":{"Page":{"mediaList":[{"id":99,"status":"PAUSED","scoreRaw":80,"progress":12,"private":true,"startedAt":{"year":2026,"month":5,"day":2},"completedAt":{"year":null,"month":null,"day":null},"media":{"chapters":40,"title":{"userPreferred":"Real"}}}]}}}"#.utf8))
            }
            return (200, [:], Data(#"{"data":{"SaveMediaListEntry":{"id":99}}}"#.utf8))
        }
        let secrets = MemorySecrets()
        let anilist = AniList(secrets: secrets, session: session())
        try anilist.finish(URL(string: "mihon://anilist-auth#access_token=abc.def&token_type=Bearer&expires_in=31536000")!)
        XCTAssertEqual(secrets.read("AniList"), Data("abc.def".utf8))
        let found = try await anilist.find(track, account: account)
        XCTAssertEqual(found?.status, .onHold)
        XCTAssertEqual(found?.libraryId, 99)
        XCTAssertEqual(found?.total, 40)
        XCTAssertNil(found?.finishedAt)
        XCTAssertEqual(TrackDate.text(found?.startedAt), "2026-05-02")
        _ = try await anilist.save(XCTUnwrap(found), account: account)
        XCTAssertEqual(sent.last["variables"]?["score"]?.int, 80)
        XCTAssertEqual(sent.last["variables"]?["status"], .text("PAUSED"))
        XCTAssertEqual(anilist.scoreName(80, account), "8")
    }

    func testMyAnimeList() async throws {
        let sent = Sent()
        StubProtocol.answer = { request in
            if request.httpMethod == "PUT" {
                sent.add(.text(String(decoding: request.sentBody, as: UTF8.self)))
                return (200, [:], Data(#"{"status":"reading","is_rereading":true,"num_chapters_read":3,"score":4,"start_date":"2026-05"}"#.utf8))
            }
            return (200, [:], Data(#"{"data":[{"node":{"id":1,"title":"A","num_chapters":0,"media_type":"light_novel"}},{"node":{"id":2,"title":"B","num_chapters":9,"media_type":"manga"}}]}"#.utf8))
        }
        let mal = MyAnimeList(secrets: secrets("MyAnimeList"), session: session())
        let manga = try await mal.search("x", type: .manga)
        XCTAssertEqual(manga.map(\.title), ["B"])
        let novels = try await mal.search("x", type: .novel)
        XCTAssertEqual(novels.map(\.title), ["A"])
        let saved = try await mal.save(track, account: account)
        XCTAssertEqual(saved.status, .rereading)
        XCTAssertNotNil(saved.startedAt)
        XCTAssertTrue(sent.last.string?.contains("num_chapters_read=3") == true)
    }

    func testHardcoverStartsARead() async throws {
        let sent = Sent()
        StubProtocol.answer = { request in
            let query = request.sentJSON["query"]?.string ?? ""
            if query.hasPrefix("query") {
                return (200, [:], Data(#"{"data":{"me":[{"user_books":[{"id":8,"status_id":2,"rating":4,"edition":{"pages":300},"book":{"title":"T","slug":"t","pages":280},"user_book_reads":[{"id":1,"progress_pages":300,"started_at":"2026-01-01","finished_at":"2026-02-01","edition":null}]}]}]}}"#.utf8))
            }
            sent.add(request.sentJSON)
            return (200, [:], Data(#"{"data":{"insert_user_book_read":{"id":2,"error":null}}}"#.utf8))
        }
        let hardcover = Hardcover(secrets: secrets("Hardcover"), session: session())
        let found = try await hardcover.find(track, account: account)
        XCTAssertEqual(found?.total, 300)
        _ = try await hardcover.save(track, account: account)
        XCTAssertEqual(sent.count, 1, "The status and the rating are the same, and the last read is over")
        XCTAssertEqual(sent.last["variables"]?["pages"]?.int, 3)
    }

    func testNovelListTakesOverTheLoginOfTheSite() async throws {
        let sent = Sent()
        StubProtocol.answer = { request in
            if request.httpMethod == "PUT" { sent.add(request.sentJSON) }
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
            XCTAssertTrue(request.url!.path.hasSuffix("/6f9619ff-8b86-d011-b42d-00c04fc964ff"))
            return (200, [:], Data(#"{"status":"PLANNED","chapter_count":1,"rating":9,"note":"mine"}"#.utf8))
        }
        let list = NovelList(secrets: MemorySecrets(), session: session())
        let text = Data(#"{"access_token":"tok","refresh_token":"r","expires_at":9999999999}"#.utf8).base64EncodedString()
        func cookie(_ name: String, _ value: String) -> HTTPCookie { HTTPCookie(properties: [.name: name, .value: value, .domain: "www.novellist.co", .path: "/"])! }
        let empty = await list.takeOver([cookie("other", "x")])
        XCTAssertFalse(empty)
        let half = text.index(text.startIndex, offsetBy: 20)
        let isTaken = await list.takeOver([cookie("novellist.1", String(text[half...])), cookie("novellist.0", "base64-" + text[..<half])])
        XCTAssertTrue(isTaken)
        var track = track
        track.score = 0
        _ = try await list.save(track, account: account)
        XCTAssertEqual(sent.last["note"], .text("mine"))
        XCTAssertEqual(sent.last["rating"]?.int, 9)
        XCTAssertEqual(sent.last["status"], .text("IN_PROGRESS"))
        // As Kotlin gives it for the same id
        XCTAssertEqual(NovelList.number(of: "00000000-0000-0001-0000-000000000003"), 2)
    }

    @MainActor func testFinishesATitle() {
        var track = track
        track.total = 10
        TrackStore.advance(&track, to: 9)
        XCTAssertEqual(track.status, .reading)
        XCTAssertNotNil(track.startedAt)
        TrackStore.advance(&track, to: 10)
        XCTAssertEqual(track.status, .completed)
        XCTAssertNotNil(track.finishedAt)
    }

    @MainActor
    func testTellsTrackersWhatWasRead() async throws {
        let library = LibraryStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var item = LibraryItem(sourceId: 9, url: "a", title: "A")
        item.type = .novel
        item.addedAt = Date()
        item = try library.database.keep(item)
        try library.database.sync((1...3).reversed().map { Chapter(url: "\($0)", name: "\($0)", number: Double($0)) }, of: item.id)
        let tracker = FakeTracker()
        let store = TrackStore(library: library, trackers: [tracker])
        store.setAccount(account, for: tracker)
        try await store.bind(TrackResult(id: 1, title: "A", url: "u", total: 3), to: item, tracker)
        XCTAssertEqual(store.tracks(of: item.id).first?.status, .planned)
        library.setRead(true, Array(library.chapters(of: item).suffix(2)))
        store.wasRead(item.id)
        for _ in 0..<50 where store.tracks(of: item.id).first?.progress != 2 { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(store.tracks(of: item.id).first?.progress, 2)
        XCTAssertEqual(store.tracks(of: item.id).first?.status, .reading)
        await store.logout(tracker)
    }

    func testDropboxFollowsChanges() {
        func entry(_ tag: String, _ path: String) -> DropboxApi.Entry { .init(tag: tag, name: String(path.split(separator: "/").last!), id: "id:\(path)", path: path, rev: "1", size: 1) }
        var files = DropboxFiles()
        files.apply([entry("folder", "/a"), entry("file", "/a/x.epub"), entry("file", "/a/y.PDF"), entry("file", "/a/z.txt"), entry("file", "/ab.pdf")])
        XCTAssertEqual(Set(files.files.keys), ["/a/x.epub", "/a/y.PDF", "/ab.pdf"])
        files.apply([entry("deleted", "/a")])
        XCTAssertEqual(Set(files.files.keys), ["/ab.pdf"])
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func add() { lock.withLock { count += 1 } }
}

final class Sent: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [JSON] = []
    var last: JSON { lock.withLock { all.last ?? .null } }
    var count: Int { lock.withLock { all.count } }
    func add(_ value: JSON) { lock.withLock { all.append(value) } }
}

final class FakeTracker: Tracker, @unchecked Sendable {
    let id: Int64 = 77
    let name = "Fake"
    let types: Set<ContentType> = [.novel]
    let codes: [(status: TrackStatus, code: Int64)] = [(.reading, 1), (.completed, 2), (.planned, 3)]
    private var entry: Track?
    func account() async throws -> TrackAccount { TrackAccount(id: "1", name: "x") }
    func logout() async {}
    func search(_: String, type _: ContentType) async throws -> [TrackResult] { [] }
    func find(_: Track, account _: TrackAccount) async throws -> Track? { entry }
    func add(_ track: Track, account: TrackAccount) async throws -> Track { try await save(track, account: account) }
    func save(_ track: Track, account _: TrackAccount) async throws -> Track { entry = track; return track }
    func delete(_: Track, account _: TrackAccount) async throws { entry = nil }
    func scores(_: TrackAccount) -> [(name: String, value: Double)] { [] }
}
