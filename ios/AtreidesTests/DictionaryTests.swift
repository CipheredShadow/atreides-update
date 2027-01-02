import XCTest
@testable import Atreides

final class DictionaryTests: XCTestCase {
    private let dictionary = WordDictionary.shared

    private func words(_ text: String) throws -> [String] { try XCTUnwrap(dictionary).lookUp(text).map(\.word) }

    func testFindsWords() throws {
        XCTAssertEqual(try words("captain").first, "captain")
        XCTAssertEqual(try words("“Captain,”").first?.lowercased(), "captain")
        XCTAssertTrue(try words("qqqqzz").isEmpty)
        XCTAssertFalse(try XCTUnwrap(dictionary).lookUp("book")[0].meanings[0].definition.isEmpty)
    }

    func testFindsWhatAFormComesFrom() throws {
        XCTAssertTrue(try words("ran").contains("run"))
        XCTAssertTrue(try words("whispered").contains("whisper"))
        XCTAssertTrue(try words("stories").contains("story"))
        XCTAssertFalse(try words("pass").contains("pa"))
    }

    func testFindsTheFirstAndLastWords() throws {
        XCTAssertFalse(try words("zygote").isEmpty)
        XCTAssertFalse(try words("a").isEmpty)
    }

    func testSuggestsWords() throws {
        let found = try XCTUnwrap(dictionary).file.words(startingWith: "libr", limit: 20)
        XCTAssertTrue(found.contains("library"))
        XCTAssertTrue(found.allSatisfy { $0.lowercased().hasPrefix("libr") })
    }
}
