import XCTest
import ZIPFoundation
@testable import Atreides

@MainActor
final class ReaderTests: XCTestCase {
    private var window: UIWindow?

    private func makeBook() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".epub")
        let archive = try Archive(url: url, accessMode: .create)
        let text = String(repeating: "<p>He had a tarry pigtail. It fell over his shoulder.</p>", count: 80)
        let files = [
            "META-INF/container.xml": "<container><rootfiles><rootfile full-path=\"book.opf\"/></rootfiles></container>",
            "book.opf": """
            <package><metadata/><manifest><item id="a" href="a.xhtml" media-type="application/xhtml+xml"/>
            <item id="b" href="b.xhtml" media-type="application/xhtml+xml"/></manifest>
            <spine><itemref idref="a"/><itemref idref="b"/></spine></package>
            """,
            "a.xhtml": "<html><body><h2>One</h2>\(text)</body></html>",
            "b.xhtml": "<html><body><h2>Two</h2>\(text)</body></html>",
        ]
        for (path, text) in files {
            let data = Data(text.utf8)
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count)) { position, size in
                data.subdata(in: Int(position)..<Int(position) + size)
            }
        }
        return url
    }

    private func open(_ item: Atreides.LibraryItem, in library: LibraryStore) throws -> TextReaderModel {
        let style = ReaderStyle(theme: .paper, size: 19, spacing: 1.6, margin: 20, usesBookFont: true)
        let model = TextReaderModel(
            OpenChapter(item: item, chapter: try XCTUnwrap(library.nextChapter(of: item))), library: library, style: style
        ) { item, _ in try EpubText(url: library.url(of: item)) }
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window = scene.map(UIWindow.init(windowScene:))
        window?.isHidden = false
        model.webView.frame = CGRect(x: 0, y: 0, width: 390, height: 700)
        window?.addSubview(model.webView)
        return model
    }

    private func wait(for what: String, _ isDone: () async -> Bool) async throws {
        for _ in 0..<150 {
            if await isDone() { return }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTFail("Waited too long for \(what)")
        throw CancellationError()
    }

    private func wait(for script: String, toBe value: String, in model: TextReaderModel) async throws {
        try await wait(for: script) {
            let found = try? await model.webView.evaluateJavaScript("String(\(script))") as? String
            return found == value
        }
    }

    func testReadsHighlightsAndKeepsThePlace() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let library = LibraryStore(folder: folder)
        await library.add([try makeBook()])
        XCTAssertNil(library.problem)
        let model = try open(try XCTUnwrap(library.items.first), in: library)
        let heading = "document.readyState === 'complete' && document.querySelector('h2')?.textContent"
        try await wait(for: heading, toBe: "One", in: model)
        XCTAssertEqual(model.names, ["One", "Two"])
        try await wait(for: "passages().length", toBe: "161", in: model)

        _ = try await model.webView.evaluateJavaScript("""
        getSelection().selectAllChildren(document.querySelector('p')); true
        """)
        model.perform(.highlight)
        try await wait(for: "the highlight") { library.highlights.count == 1 }
        XCTAssertEqual(library.highlights[0].quote, "He had a tarry pigtail. It fell over his shoulder.")
        try await wait(for: "document.querySelectorAll('mark[data-highlight]').length", toBe: "1", in: model)

        model.moveForward()
        try await wait(for: heading, toBe: "Two", in: model)
        try await wait(for: "document.querySelectorAll('mark[data-highlight]').length", toBe: "0", in: model)
        _ = try await model.webView.evaluateJavaScript("window.scrollTo(0, (document.scrollingElement.scrollHeight - innerHeight) / 2); true")
        try await wait(for: "the place") { abs(model.place.fraction - 0.5) < 0.02 }

        let reopened = LibraryStore(folder: folder)
        XCTAssertEqual(reopened.highlights.map(\.start), library.highlights.map(\.start))
        XCTAssertEqual(reopened.highlights.map(\.quote), library.highlights.map(\.quote))
        let item = try XCTUnwrap(reopened.items.first)
        XCTAssertEqual(Double(item.lastPlace), 7500, accuracy: 150)
        let second = try open(item, in: reopened)
        try await wait(for: heading, toBe: "Two", in: second)
        try await wait(for: "the saved place") { abs(second.place.fraction - 0.5) < 0.03 }
    }

    func testRefusesWhatIsNotABook() async throws {
        let library = LibraryStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".epub")
        try Data("not a book".utf8).write(to: file)
        await library.add([file])
        XCTAssertNotNil(library.problem)
        XCTAssertTrue(library.items.isEmpty)
    }
}
