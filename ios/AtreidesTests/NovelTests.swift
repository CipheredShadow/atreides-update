import XCTest
@testable import Atreides

@MainActor
final class NovelTests: XCTestCase {
    private let code = """
    "use strict";
    var fetchApi = require("@libs/fetch").fetchApi;
    exports.default = {
      id: "site", name: "Site", version: "1.0.0", site: "https://novels.example",
      popularNovels: function (page) { return Promise.resolve(page > 1 ? [] : [{ name: "First", path: "/1", cover: "//img.example/1.jpg" }]); },
      searchNovels: function (term) { return Promise.resolve([{ name: term, path: "/2" }]); },
      parseNovel: function (path) {
        return fetchApi("https://novels.example/count").then(function (response) { return response.text(); }).then(function (text) {
        var count = Number(text);
        var chapters = [];
        for (var i = 1; i <= count; i++) chapters.push({ name: "Chapter " + i, path: "/c" + i });
        return { path: path, name: "First", author: "Someone", genres: "Fantasy, Action", status: "Ongoing", summary: " Long ago ", chapters: chapters };
        });
      },
      parseChapter: function (path) { return Promise.resolve("<p>Text of " + path + "</p><img src='/a.png'><script>alert(1)</script>"); }
    };
    """

    private func store(chapters: @escaping () -> Int) async throws -> NovelStore {
        StubProtocol.answer = { _ in (200, ["Content-Type": "text/plain"], Data("\(chapters())".utf8)) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let novels = NovelStore(library: LibraryStore(folder: folder), configuration: StubProtocol.configuration)
        let listing = #"{"id":"site","name":"Site","site":"https://novels.example","lang":"English","version":"1.0.0","url":"https://x.example/a.js","iconUrl":"https://x.example/a.png"}"#
        try await novels.install(JSONDecoder().decode(NovelListing.self, from: Data(listing.utf8)), source: code)
        return novels
    }

    func testFromBrowsingToReading() async throws {
        var count = 2
        let novels = try await store { count }
        let library = novels.library
        let source = NovelSourceId.of("site")
        let found = try await novels.novels(of: source, .popular, page: 1)
        XCTAssertEqual(found.map(\.cover), ["https://img.example/1.jpg"])
        let searched = try await novels.novels(of: source, .search("dune"), page: 1)
        XCTAssertEqual(searched.map(\.title), ["dune"])

        let item = try library.database.keep(found[0])
        library.setInLibrary(true, item)
        let first = try await novels.update(item)
        XCTAssertEqual(first, [], "The chapters of a new title are not news")
        let kept = try XCTUnwrap(library.item(item.id))
        XCTAssertEqual(kept.genres, ["Fantasy", "Action"])
        XCTAssertEqual(kept.status, 1)
        XCTAssertEqual(kept.summary, "Long ago")
        XCTAssertEqual(library.chapters(of: kept).map(\.name), ["Chapter 2", "Chapter 1"])

        count = 3
        let added = try await novels.update(kept)
        XCTAssertEqual(added.map(\.name), ["Chapter 3"])

        let chapter = try XCTUnwrap(library.nextChapter(of: kept))
        XCTAssertEqual(chapter.name, "Chapter 1")
        let html = try await novels.text(of: chapter, source: source).html(of: 0)
        XCTAssertTrue(html.contains("Text of /c1"))
        XCTAssertFalse(html.contains("alert(1)"))

        try await novels.download(chapter, source: source)
        XCTAssertEqual(try library.database.chapter(chapter.id)?.isDownloaded, true)
        novels.deleteDownload(of: chapter)
        XCTAssertFalse(FileManager.default.fileExists(atPath: novels.textFile(of: chapter).path))
    }

    func testRecognizesChapterNumbers() {
        func number(_ name: String) -> Double? { ChapterNumbers.recognize([(name, nil)], title: "Dungeon 2")[0] }
        XCTAssertEqual(number("Chapter 12: The 3 kings"), 12)
        XCTAssertEqual(number("Dungeon 2 - 45"), 45)
        XCTAssertEqual(number("Vol. 3 Ch. 7.5"), 7.5)
        XCTAssertEqual(number("Chapter 5 Part 2"), 5.2)
        XCTAssertNil(number("Prologue"))
        let shared = ["Group 2 385", "Group 2 386", "Group 2 387"].map { ($0, Double?.none) }
        XCTAssertEqual(ChapterNumbers.recognize(shared, title: "x"), [385, 386, 387])
    }

    func testFiltersChapters() {
        let chapters = (0..<4).map { index -> Chapter in
            var chapter = Chapter(url: "\(index)", name: "\(index)")
            chapter.isRead = index > 1
            chapter.isBookmarked = index == 3
            return chapter
        }
        var filter = ChapterFilter(flags: 0)
        filter.isAscending = true
        filter.onlyUnread = true
        XCTAssertEqual(filter.apply(to: chapters).map(\.name), ["1", "0"])
        filter.onlyUnread = false
        filter.onlyBookmarked = true
        XCTAssertEqual(filter.apply(to: chapters).map(\.name), ["3"])
    }
}
