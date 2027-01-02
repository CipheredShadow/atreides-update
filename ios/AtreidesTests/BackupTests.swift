import XCTest
@testable import Atreides

@MainActor
final class BackupTests: XCTestCase {
    func testALibraryComesBackFromItsBackup() throws {
        let first = try LibraryDatabase(url: nil)
        var novel = LibraryItem(sourceId: -7_034_567_890_123, url: "n/1", title: "Shadow Slave", author: "G", genres: ["Action", "Fantasy"], status: 1, cover: "https://x/c.jpg")
        novel.type = .novel
        novel.addedAt = Date(milliseconds: 1_700_000_000_123)
        novel.notes = "Ünicode ✓"
        novel.halfStars = 9
        novel = try first.keep(novel)
        let chapters = try first.sync([Chapter(url: "b", name: "Two", number: 2.1), Chapter(url: "a", name: "One", number: 1)], of: novel.id)
        try first.setRead(true, of: [chapters[1].id])
        try first.setPlace(4321, isRead: false, of: chapters[0].id)
        try first.setBookmarked(true, of: chapters[0].id)
        try first.addHistory(chapters[0], at: Date(milliseconds: 1_700_000_100_000), seconds: 65)
        try first.addSession(ReadingSession(itemId: novel.id, readAt: Date(milliseconds: 1_700_000_100_000), seconds: 65))
        _ = try first.save(Highlight(itemId: novel.id, chapterId: chapters[0].id, section: 0, start: 4, end: 9, progress: 12, quote: "words", note: "n", tint: .rose, createdAt: Date(milliseconds: 1_700_000_200_000)))
        try first.setCategories([try first.addCategory("Best")], of: novel.id)
        try first.save(TrackRow(track: Track(itemId: novel.id, trackerId: 2, remoteId: 99, url: "https://t", title: "SS", progress: 1, total: 5, score: 8.5), status: 3))

        let data = try Backup(database: first).create { _ in "Novel Bin" }
        Exchange.keep(data, "ios.tachibk")
        let second = try LibraryDatabase(url: nil)
        for _ in 0..<2 {
            let summary = try Backup(database: second).restore(data)
            XCTAssertEqual(summary.titles, 1)
            XCTAssertEqual(summary.sources, [-7_034_567_890_123: "Novel Bin"])
            let item = try XCTUnwrap(try second.library().first)
            XCTAssertEqual([item.title, item.author, item.notes, item.cover], ["Shadow Slave", "G", "Ünicode ✓", "https://x/c.jpg"])
            XCTAssertEqual(item.genres, ["Action", "Fantasy"])
            XCTAssertEqual(item.addedAt?.milliseconds, 1_700_000_000_123)
            XCTAssertEqual([item.halfStars, item.type.rawValue], [9, 1])
            let restored = try second.chapters(of: item.id)
            XCTAssertEqual(restored.map(\.number), [2.1, 1])
            XCTAssertEqual(restored.map(\.isRead), [false, true])
            XCTAssertEqual(restored[0].lastPlace, 4321)
            XCTAssertTrue(restored[0].isBookmarked)
            XCTAssertEqual(try second.history().map(\.readAt.milliseconds), [1_700_000_100_000])
            XCTAssertEqual(try second.sessions().map(\.seconds), [65])
            XCTAssertEqual(try second.highlights().map(\.tint), [.rose])
            XCTAssertEqual(try second.categories().map(\.name), ["Best"])
            XCTAssertEqual(try second.categoriesByItem()[item.id]?.count, 1)
            let track = try XCTUnwrap(try second.tracks(of: item.id).first)
            XCTAssertEqual([track.track.remoteId, track.status], [99, 3])
            XCTAssertEqual(track.track.score, 8.5)
        }
    }

    /// The file was written by the classes of the Android app.
    func testReadsABackupFromAndroid() throws {
        let file = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "android", withExtension: "tachibk"))
        let database = try LibraryDatabase(url: nil)
        let summary = try Backup(database: database).restore(Data(contentsOf: file))
        XCTAssertEqual(summary.manga, 1)
        XCTAssertEqual(summary.sources, [2_499_283_573_021_220_255: "MangaDex"])
        let items = try database.library()
        let manga = try XCTUnwrap(items.first { $0.title == "Berserk" })
        XCTAssertTrue(manga.needsAndroid)
        let chapters = try database.chapters(of: manga.id)
        // In the order of the source, though the backup has them in another
        XCTAssertEqual(chapters.map(\.name), ["Ch. 3", "Extra", "Ch. 1.5", "Ch. 0"])
        XCTAssertEqual(chapters.map(\.number), [3, nil, 1.5, 0])
        XCTAssertEqual(chapters.map(\.isRead), [false, false, true, true])
        XCTAssertEqual(chapters.map(\.lastPlace), [0, 0, 7, 0])
        let track = try XCTUnwrap(try database.tracks(of: manga.id).first)
        XCTAssertEqual([track.track.trackerId, track.track.remoteId, track.status], [2, 30002, 1])
        let names = Dictionary(uniqueKeysWithValues: try database.categories().map { ($0.id, $0.name) })
        let chosen = try database.categoriesByItem()
        XCTAssertEqual(chosen[manga.id]?.map { names[$0] }, ["Seinen"])

        let novel = try XCTUnwrap(items.first { $0.title == "A novel" })
        XCTAssertEqual(novel.type, .novel)
        XCTAssertEqual(novel.halfStars, 9)
        XCTAssertEqual(chosen[novel.id]?.count, 2)
        let highlight = try XCTUnwrap(try database.highlights().first)
        XCTAssertEqual([highlight.section, highlight.start, highlight.end], [0, 0, 5])
        XCTAssertEqual(try database.sessions().map(\.seconds), [61])
    }

    func testRefusesWhatIsNoBackup() throws {
        let backup = Backup(database: try LibraryDatabase(url: nil))
        for data in [Data(), Data("hello there".utf8), Data([0x1F, 0x8B, 8, 0, 1, 2, 3]), Data([0x0A, 0xFF, 0xFF, 0xFF, 0xFF, 0x0F])] { XCTAssertThrowsError(try backup.restore(data)) }
    }

    func testMovesATitleToAnotherSource() throws {
        let database = try LibraryDatabase(url: nil)
        var old = LibraryItem(sourceId: 5, url: "o", title: "T")
        old.addedAt = Date(milliseconds: 5000)
        old.type = .novel
        old = try database.keep(old)
        let new = try database.keep(LibraryItem(sourceId: 6, url: "n", title: "T"))
        let read = try database.sync([Chapter(url: "2", name: "2", number: 2), Chapter(url: "1", name: "1", number: 1)], of: old.id)
        try database.setRead(true, of: read.map(\.id))
        try database.sync([Chapter(url: "c", name: "3", number: 3), Chapter(url: "b", name: "2", number: 2), Chapter(url: "a", name: "1", number: 1)], of: new.id)
        try database.move(old.id, to: new.id)
        XCTAssertEqual(try database.library().map(\.id), [new.id])
        XCTAssertEqual(try database.library()[0].unreadCount, 1)
    }
}

/// Leaves what the app writes outside of the simulator, to read it with the Android app.
enum Exchange {
    static func keep(_ data: Data, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/atreides-exchange")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appendingPathComponent(name))
    }
}
