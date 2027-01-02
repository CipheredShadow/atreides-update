import XCTest
@testable import Atreides

@MainActor
final class CircleTests: XCTestCase {
    private let friend = "6f9619ff-8b86-d011-b42d-00c04fc964ff"

    private func library() throws -> LibraryStore { LibraryStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)) }

    /// As Android writes it.
    private func page(updatedAt: String = "2027-01-01T10:00:00.123456789Z", name: String = "Zoë", comment: String = "") -> Data {
        Data("""
        {"member":{"id":"\(friend)","name":"\(name)","mood":"good"},"updatedAt":"\(updatedAt)",
        "shares":[{"title":{"type":"Novel","title":"Shadow Slave","cover":"https://x/c.jpg","sourceId":-5,"url":"a"},"note":"Read it","rating":9,"sharedAt":"2027-01-01T09:00:00Z"}],
        "comments":[{"id":"c1","title":{"type":"Novel","title":"Shadow Slave!","sourceId":8,"url":"b"},"text":"Ha",
        "anchor":{"chapterName":"Two","chapterNumber":2.0,"progress":5000,"text":{"section":0,"start":3,"end":9,"quote":"“a b”"}},"writtenAt":"2027-01-01T09:30:00Z"\(comment)}],"polls":[]}
        """.utf8)
    }

    func testReadsAPageFromAndroid() throws {
        let page = try CirclePage.read(page())
        XCTAssertEqual(page.member.name, "Zoë")
        XCTAssertEqual(page.shares?[0].title.type, .novel)
        XCTAssertEqual(page.shares?[0].title.key, page.comments?[0].title.key)
        XCTAssertEqual(page.comments?[0].anchor?.text?.quote, "“a b”")
        XCTAssertEqual(page.updatedAt.timeIntervalSince1970, 1_798_797_600.123, accuracy: 0.001)
    }

    /// The file was written by the Android app.
    func testReadsAndSendsTheFileOfAnAndroidFriend() throws {
        let file = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "android-circle", withExtension: "json"))
        let page = try CirclePage.read(Data(contentsOf: file))
        XCTAssertEqual(page.shares?.map(\.rating), [9, nil])
        XCTAssertEqual(page.shares?[0].recipients, ["a", "b"])
        XCTAssertEqual(page.readings?.map(\.status), [.reading, .planned])
        XCTAssertEqual(page.comments?[1].anchor?.page?.x, 0.25)
        XCTAssertNotNil(page.comments?[1].opensOn)
        XCTAssertEqual(page.comments?[2].parentId, "c1")
        XCTAssertEqual(page.resolved, ["c2"])
        Exchange.keep(try page.data(), "ios-circle.json")
    }

    func testAPageIsTheSameAfterItWasSent() throws {
        let sent = try CirclePage.read(page())
        let data = try sent.data()
        let text = String(decoding: data, as: UTF8.self)
        let received = try CirclePage.read(data)
        XCTAssertEqual(received.shares, sent.shares)
        XCTAssertEqual(received.comments, sent.comments)
        // Names of fields that Android wouldn't find, or values it couldn't take, would show here
        XCTAssertTrue(text.contains(#""type":"Novel""#))
        XCTAssertFalse(text.contains("null"))
    }

    func testRefusesWhatIsNoPage() {
        for text in ["", "{}", #"{"member":{"id":"../../mine","name":"A"},"updatedAt":"2027-01-01T00:00:00Z"}"#, #"{"member":{"id":"\#(friend)","name":" "},"updatedAt":"2027-01-01T00:00:00Z"}"#] {
            XCTAssertThrowsError(try CirclePage.read(Data(text.utf8)))
        }
    }

    func testFriendsJoinOnlyWhenTheyAreLetIn() throws {
        let library = try library()
        let circle = CircleStore(library: library)
        XCTAssertEqual(circle.check(try CirclePage.read(page())), .notJoined)
        circle.join("Me")
        let first = try CirclePage.read(page())
        XCTAssertEqual(circle.check(first), .newMember)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        try page().write(to: file)
        circle.add(file)
        XCTAssertNotNil(circle.asking)
        XCTAssertEqual(circle.circle?.friends.count, 0)
        circle.accept(first)
        XCTAssertEqual(circle.circle?.shelf.map(\.title.title), ["Shadow Slave"])
        XCTAssertEqual(circle.check(first), .nothingNew)
        XCTAssertEqual(circle.check(try CirclePage.read(page(updatedAt: "2027-01-02T00:00:00Z"))), .newer)
        XCTAssertEqual(CircleStore(library: library).circle?.friends.first?.member.name, "Zoë")
        circle.remove(friend)
        XCTAssertEqual(CircleStore(library: library).circle?.friends.count, 0)
    }

    func testSpoilersWaitForTheReader() throws {
        let circle = Circle(mine: CirclePage(member: .init(id: "me", name: "Me"), updatedAt: Date()), friends: [try CirclePage.read(page())])
        let thread = try XCTUnwrap(circle.threads.first)
        func progress(_ place: Int, later: Bool = false) -> CircleProgress {
            CircleProgress(type: .novel, chapters: [Chapter(id: 2, url: "3", name: "Three", number: 3, lastPlace: later ? 1 : 0), Chapter(id: 1, url: "2", name: "II", number: 2, lastPlace: place)])
        }
        XCTAssertEqual(thread.lock(for: progress(4999)), .atPlace)
        XCTAssertNil(thread.lock(for: progress(5000)))
        XCTAssertNil(thread.lock(for: progress(0, later: true)))
        XCTAssertNil(thread.lock(for: progress(0), isAtPlace: true))

        let dated = Circle(mine: circle.mine, friends: [try CirclePage.read(page(comment: #","opensOn":"2999-01-01T00:00:00Z""#))])
        if case .untilDate = dated.threads[0].lock(for: progress(9999), isAtPlace: true) {} else { XCTFail("open too early") }
        let after = Circle(mine: circle.mine, friends: [try CirclePage.read(page(comment: #","opensAfterChapter":2.0"#))])
        XCTAssertEqual(after.threads[0].lock(for: progress(9999)), .afterChapter(2))
    }

    func testTellsHowFarTheReaderGot() throws {
        let library = try library()
        var novel = LibraryItem(sourceId: 9, url: "x", title: "shadow slave")
        novel.type = .novel
        novel.addedAt = Date()
        novel = try library.database.keep(novel)
        let chapters = try library.database.sync([Chapter(url: "2", name: "2", number: 2), Chapter(url: "1", name: "1", number: 1)], of: novel.id)
        library.reload()
        let circle = CircleStore(library: library)
        circle.join("Me")
        let title = CirclePage.Title(novel)
        circle.setReading(title, .planned)
        library.setRead(true, [chapters[1]])
        circle.catchUp()
        XCTAssertEqual(circle.circle?.mine.readings?.first?.status, .reading)
        XCTAssertEqual(circle.circle?.mine.readings?.first?.chapter, 1)
        circle.setReading(title, nil)
        XCTAssertEqual(circle.circle?.mine.readings, [])
    }
}
