import XCTest
@testable import Atreides

@MainActor
final class PaperTests: XCTestCase {
    private func library() -> LibraryStore { LibraryStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)) }

    func testPagesSurviveBeingSavedAsProgress() {
        for count in [1, 7, 320, 1225, 9999] {
            for page in 0...count { XCTAssertEqual(PaperPages.page(at: PaperPages.progress(of: page, count: count), count: count), page) }
        }
        XCTAssertEqual(PaperPages.progress(of: 319, count: 320), 9969)
    }

    func testTheTimerOnlyCountsWhileItRuns() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var session = PaperSession(itemId: 1)
        session.resume(start)
        session.pause(start + 600)
        XCTAssertEqual(session.elapsed(start + 3600), 600)
        session.resume(start + 3600)
        session.resume(start + 3700)
        XCTAssertEqual(session.elapsed(start + 3900), 900)
        XCTAssertEqual(session.elapsed(start), 600)
    }

    func testSearches() {
        XCTAssertEqual(OpenLibrary.query("978-0-7352-1129-2"), "isbn:9780735211292")
        XCTAssertEqual(OpenLibrary.query("1984"), "1984")
        XCTAssertEqual(OpenLibrary.query("Atomic Habits: (An Easy \"Way\")"), "Atomic Habits An Easy Way")
        XCTAssertNil(OpenLibrary.query("  "))
    }

    func testReadsLists() throws {
        let goodreads = "\u{FEFF}Title,Author,ISBN,ISBN13,My Rating,Number of Pages,Date Read,Exclusive Shelf,My Review\r\n"
            + "\"Mort (Discworld, #4)\",Terry  Pratchett,\"=\"\"0061020680\"\"\",\"=\"\"9780061020681\"\"\",5,243,2026/03/09,read,\"Best \"\"Death\"\" book.<br/>Truly, <i>yes</i>\"\r\n"
            + "Now,Else,\"=\"\"080442957X\"\"\",\"=\"\"\"\"\",0,12,,currently-reading,\r\n"
        let books = try XCTUnwrap(ListedBook.list(goodreads))
        XCTAssertEqual(books.count, 2)
        XCTAssertEqual(books[0].author, "Terry Pratchett")
        XCTAssertEqual(books[0].isbn, "9780061020681")
        XCTAssertEqual(books[0].review, "Best \"Death\" book.\nTruly, yes")
        XCTAssertEqual(books[0].shelf, .read)
        XCTAssertEqual(books[1].isbn, "080442957X")
        XCTAssertNil(books[1].stars)
        let storyGraph = "Title,Authors,ISBN/UID,Read Status,Last Date Read,Star Rating,Review\n\"Line\nbreak\",\"A, B\",9780061020681,read,2026-13-40,3.75,\n"
        XCTAssertEqual(ListedBook.list(storyGraph)?.first?.title, "Line\nbreak")
        XCTAssertNil(ListedBook.list(storyGraph)?.first?.readOn)
        XCTAssertNil(ListedBook.list("Title,Author\nA,B"))
    }

    func testImportsAListOnce() async throws {
        let library = library()
        let catalogue = OpenLibrary { _ in
            Data(#"{"numFound":1,"docs":[{"key":"/works/OL1W","title":"Mort","author_name":["Terry Pratchett"],"cover_i":4,"number_of_pages_median":240,"isbn":["9780061020681"],"subject":["Fantasy","a/b"]}]}"#.utf8)
        }
        let paper = PaperStore(library: library, catalogue: catalogue, pause: 0)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).csv")
        try Data("Title,Author,ISBN13,My Rating,Number of Pages,Date Read,Exclusive Shelf\n\"Mort (Discworld, #4)\",Terry Pratchett,9780061020681,4,243,2026/03/09,read\nRare,No One,,0,,,to-read\n".utf8).write(to: file)
        await paper.importList(file)
        XCTAssertEqual(paper.importing, .done(added: 2, skipped: 0))
        let mort = try XCTUnwrap(library.items.first { $0.title == "Mort" })
        XCTAssertTrue(mort.isFinished)
        XCTAssertEqual([mort.pageCount, mort.halfStars], [243, 8])
        XCTAssertEqual(mort.genres, ["Fantasy"])
        XCTAssertEqual(library.items.first { $0.title == "Rare" }?.url, "by-hand/rare no one")
        await paper.importList(file)
        XCTAssertEqual(paper.importing, .done(added: 0, skipped: 2))
    }

    func testFinishingASessionKeepsThePage() throws {
        let library = library()
        let paper = PaperStore(library: library)
        var book = PaperStore.byHand("Mort")
        book.pageCount = 200
        book = try paper.keep(book, inLibrary: true)
        paper.toggleTimer(book)
        paper.finish(book, page: 50, minutes: 12)
        XCTAssertNil(paper.session)
        XCTAssertEqual(library.items[0].percent, 25)
        XCTAssertEqual(library.activity.totalMinutes, 12)
        paper.finish(library.items[0], page: 200, minutes: 1)
        XCTAssertTrue(library.items[0].isFinished)
    }
}
