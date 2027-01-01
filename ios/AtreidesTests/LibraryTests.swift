import XCTest
@testable import Atreides

@MainActor
final class LibraryTests: XCTestCase {
    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func novel(in database: LibraryDatabase) throws -> Atreides.LibraryItem {
        var novel = LibraryItem(sourceId: 9, url: "a", title: "A novel")
        novel.type = .novel
        novel.addedAt = Date(milliseconds: 1000)
        novel.genres = ["Fantasy"]
        return try database.keep(novel)
    }

    /// The library of someone who updates from 0.1.0 has to be there afterwards.
    func testMovesTheLibraryOfTheFirstVersion() throws {
        let folder = try folder()
        let id = "6F9619FF-8B86-D011-B42D-00C04FC964FF"
        let old = """
        {"items":[{"id":"\(id)","type":"book","title":"Treasure Island","author":"Robert Louis Stevenson","format":"epub",
        "file":"x.epub","hasCover":true,"progress":2500,"addedAt":700000000,"openedAt":700000100,"rating":4.5}],
        "highlights":[{"id":1,"itemId":"\(id)","section":1,"start":2,"end":9,"quote":"pigtail","note":"tar","tint":"blue",
        "chapter":"One","createdAt":700000200}],"readingTime":{"2026-12-30":600,"2026-12-31":120}}
        """
        try Data(old.utf8).write(to: folder.appendingPathComponent("library.json"))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Covers"), withIntermediateDirectories: true)
        try Data("cover".utf8).write(to: folder.appendingPathComponent("Covers/\(id)"))

        for _ in 0..<2 {
            let library = LibraryStore(folder: folder)
            XCTAssertNil(library.problem)
            XCTAssertEqual(library.items.count, 1)
            let item = library.items[0]
            XCTAssertEqual(item.percent, 25)
            XCTAssertEqual(item.type, .book)
            XCTAssertEqual(item.halfStars, 9)
            XCTAssertTrue(item.isReading)
            XCTAssertEqual(library.highlights.map(\.quote), ["pigtail"])
            XCTAssertEqual(library.highlights[0].tint, .sky)
            XCTAssertEqual(library.activity.totalMinutes, 12)
            XCTAssertTrue(FileManager.default.fileExists(atPath: library.coverURL(of: item).path))
        }
    }

    func testAnUnreadableOldLibraryIsKept() throws {
        let folder = try folder()
        let file = folder.appendingPathComponent("library.json")
        try Data("{".utf8).write(to: file)
        let library = LibraryStore(folder: folder)
        XCTAssertNotNil(library.problem)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testKeepsWhatWasReadWhenChaptersChange() throws {
        let database = try LibraryDatabase(url: nil)
        let item = try novel(in: database)
        XCTAssertEqual(item.genres, ["Fantasy"])
        let first = try database.sync([Chapter(url: "2", name: "Two", number: 2), Chapter(url: "1", name: "One", number: 1)], of: item.id)
        XCTAssertEqual(first.count, 2)
        try database.setRead(true, of: [try XCTUnwrap(first.last).id])
        XCTAssertEqual(try database.item(item.id)?.unreadCount, 1)

        // The first one has another address now
        let second = try database.sync([
            Chapter(url: "3", name: "Three", number: 3), Chapter(url: "2", name: "Two!", number: 2), Chapter(url: "1b", name: "One", number: 1),
        ], of: item.id)
        XCTAssertEqual(second.map(\.name), ["Three"])
        let chapters = try database.chapters(of: item.id)
        XCTAssertEqual(chapters.map(\.name), ["Three", "Two!", "One"])
        XCTAssertEqual(chapters.map(\.isRead), [false, false, true])
        XCTAssertEqual(try database.updates().count, 3)
    }

    func testGoesOnWithTheChapterThatIsNext() throws {
        let library = LibraryStore(folder: try folder())
        let item = try novel(in: library.database)
        try library.database.sync([Chapter(url: "2", name: "Two"), Chapter(url: "1", name: "One")], of: item.id)
        library.reload()
        library.open(library.items[0])
        XCTAssertEqual(library.opened?.chapter.name, "One")
        library.setPlace(TextProgress.maximum, isRead: true, of: try XCTUnwrap(library.opened?.chapter))
        library.open(library.items[0])
        XCTAssertEqual(library.opened?.chapter.name, "Two")
        XCTAssertEqual(library.items[0].percent, 50)
        XCTAssertEqual(try library.database.history().count, 2)
    }

    func testCategories() throws {
        let library = LibraryStore(folder: try folder())
        let item = try novel(in: library.database)
        library.addCategory("Later")
        library.addCategory("Best")
        library.setCategories([library.categories[1].id], of: item)
        library.save([library.categories[1]])
        XCTAssertEqual(library.categories.map(\.name), ["Best"])
        XCTAssertEqual(library.categoriesByItem[item.id], [library.categories[0].id])
    }

    func testCountsDaysInARow() {
        let today = Date()
        func session(_ daysAgo: Int, _ seconds: Int) -> ReadingSession { ReadingSession(readAt: Calendar.current.date(byAdding: .day, value: -daysAgo, to: today)!, seconds: seconds) }
        XCTAssertEqual(ReadingActivity(sessions: [session(1, 90), session(2, 60), session(4, 600)]).streak(today: today), 2)
        XCTAssertEqual(ReadingActivity(sessions: [session(0, 70), session(1, 30)]).streak(today: today), 1)
        XCTAssertEqual(ReadingActivity(sessions: [session(3, 90), session(4, 60), session(5, 600)]).longestStreak, 3)
    }

    func testPagesComeBackAsTheyWere() {
        for count in [2, 3, 7, 480] {
            for page in 0..<count { XCTAssertEqual(PageProgress.page(at: PageProgress.progress(of: page, count: count), count: count), page) }
        }
    }
}
