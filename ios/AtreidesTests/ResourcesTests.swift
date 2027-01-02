import UIKit
import XCTest
@testable import Atreides

final class ResourcesTests: XCTestCase {
    func testBookFontsAreInstalled() {
        XCTAssertNotNil(UIFont(name: BookFont.regular, size: 12))
        XCTAssertNotNil(UIFont(name: BookFont.semibold, size: 12))
    }

    func testSharedFilesAreInTheApp() {
        XCTAssertNotNil(Bundle.main.url(forResource: "dictionary", withExtension: "dat"))
        XCTAssertNotNil(Bundle.main.url(forResource: "runtime", withExtension: "js"))
    }
}
