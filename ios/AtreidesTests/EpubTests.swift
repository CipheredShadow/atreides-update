import XCTest
import ZIPFoundation
@testable import Atreides

final class EpubTests: XCTestCase {
    private func book(_ files: [String: String]) throws -> EpubText {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".epub")
        let archive = try Archive(url: url, accessMode: .create)
        for (path, text) in files {
            let data = Data(text.utf8)
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count)) { position, size in
                data.subdata(in: Int(position)..<Int(position) + size)
            }
        }
        return try EpubText(url: url)
    }

    private func package(_ prefix: String = "") -> String {
        let p = prefix
        return """
        <?xml version="1.0"?><\(p)package xmlns:dc="http://purl.org/dc/elements/1.1/"><\(p)metadata>
        <dc:title>Treasure Island</dc:title><dc:creator>Robert Louis Stevenson</dc:creator>
        <\(p)meta name="cover" content="img"/></\(p)metadata><\(p)manifest>
        <\(p)item id="one" href="text/one%20a.xhtml" media-type="application/xhtml+xml"/>
        <\(p)item id="two" href="text/two.xhtml" media-type="application/xhtml+xml"/>
        <\(p)item id="img" href="cover.jpg" media-type="image/jpeg"/>
        <\(p)item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/></\(p)manifest>
        <\(p)spine toc="ncx"><\(p)itemref idref="one"/><\(p)itemref idref="two"/></\(p)spine></\(p)package>
        """
    }

    private func files(_ prefix: String = "") -> [String: String] {
        [
            "META-INF/container.xml": "<container><rootfiles><rootfile full-path=\"OPS/book.opf\"/></rootfiles></container>",
            "OPS/book.opf": package(prefix),
            "OPS/toc.ncx": """
            <ncx><navMap><navPoint><navLabel><text>The Old Sea Dog</text></navLabel><content src="text/one%20a.xhtml#x"/></navPoint></navMap></ncx>
            """,
            "OPS/text/one a.xhtml": "<html><body><p>One</p></body></html>",
            "OPS/text/two.xhtml": "<html><body><h2>Black <i>Dog</i></h2><p>Two</p></body></html>",
            "OPS/cover.jpg": "image",
        ]
    }

    func testReadsTheBook() throws {
        for prefix in ["", "opf:"] {
            let book = try book(files(prefix))
            XCTAssertEqual(book.title, "Treasure Island")
            XCTAssertEqual(book.author, "Robert Louis Stevenson")
            XCTAssertEqual(book.sections.map(\.path), ["OPS/text/one a.xhtml", "OPS/text/two.xhtml"])
            XCTAssertEqual(book.sections.map(\.title), ["The Old Sea Dog", "Black Dog"])
            XCTAssertEqual(try book.coverPath(), "OPS/cover.jpg")
        }
    }

    func testResolvesPaths() {
        XCTAssertEqual(EpubText.resolve("a/b/c.html", "../d%20e.png#x"), "a/d e.png")
        XCTAssertEqual(EpubText.resolve("a/b.html", "#x"), "a/b.html")
        XCTAssertEqual(EpubText.resolve("a/b.html", "/c.html"), "c.html")
        XCTAssertEqual(EpubText.resolve("a.html", "b+c.html"), "b+c.html")
    }

    func testKeepsOnlyWhatIsNeededToRead() throws {
        var files = files()
        files["OPS/text/two.xhtml"] = """
        <html><body><script>bad()</script><p onclick="bad()">First</p><p>Second <a href="one%20a.xhtml#x">link</a></p>
        <svg><image xlink:href="../cover.jpg"/></svg><iframe src="https://example.org"></iframe></body></html>
        """
        let book = try book(files)
        let document = try XCTUnwrap(book.document(at: "OPS/text/two.xhtml"))
        let html = try ReaderPage.sanitize(document, path: "OPS/text/two.xhtml")
        XCTAssertFalse(html.contains("bad()"))
        XCTAssertFalse(html.contains("iframe"))
        XCTAssertTrue(html.contains("<p>First</p>\n"), html)
        XCTAssertTrue(html.contains("atreides-book://book/OPS/cover.jpg"), html)
        XCTAssertTrue(html.contains("atreides-book://book/OPS/text/one%20a.xhtml#x"), html)
        XCTAssertEqual(ReaderPage.path(of: try XCTUnwrap(URL(string: "atreides-book://book/OPS/text/one%20a.xhtml#x"))), "OPS/text/one a.xhtml")
    }

    func testKeepsThePlaceInABook() {
        let progress = TextProgress(sectionSizes: [100, 300, 600])
        XCTAssertEqual(progress.progress(at: .init(section: 1, fraction: 0.5)), 2500)
        XCTAssertEqual(progress.place(at: 2500), .init(section: 1, fraction: 0.5))
        XCTAssertEqual(progress.progress(at: .init(section: 0, fraction: 1)), 999)
        XCTAssertEqual(progress.progress(at: .init(section: 2, fraction: 1)), TextProgress.maximum)
    }

    func testNamesTheParts() {
        XCTAssertEqual(TextContents.names(of: [nil, "One", nil, "Two"]), ["Start", "One", "One", "Two"])
        XCTAssertEqual(TextContents.entries(of: ["Start", "One", "One", "Two"]).map(\.section), [0, 1, 3])
        XCTAssertEqual(TextContents.names(of: [nil, nil]), ["Section 1", "Section 2"])
    }
}
