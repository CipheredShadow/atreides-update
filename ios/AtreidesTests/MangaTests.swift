import XCTest
import ZIPFoundation
@testable import Atreides

@MainActor
final class MangaTests: XCTestCase {
    private func archive(_ name: String, in folder: URL, info: String? = nil) throws -> URL {
        let file = folder.appendingPathComponent(name)
        let archive = try XCTUnwrap(Archive(url: file, accessMode: .create))
        let image = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 40)).pngData { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 20, height: 40))
        }
        var entries = ["10.png": image, "2.png": image, "1.png": image, "__MACOSX/1.png": image, "notes.txt": Data("x".utf8)]
        entries["ComicInfo.xml"] = info.map { Data($0.utf8) }
        for (path, data) in entries.sorted(by: { $0.key < $1.key }) {
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count)) { position, size in data.subdata(in: Int(position)..<Int(position) + size) }
        }
        return file
    }

    func testNamesOfFiles() {
        func check(_ name: String, _ series: String, _ number: Double?) {
            let parts = MangaFile.parts(of: name)
            XCTAssertEqual(parts.series, series)
            XCTAssertEqual(parts.number, number)
        }
        check("Blame! - Chapter 12", "Blame!", 12)
        check("One Piece Ch.1044.5", "One Piece", 1044.5)
        check("Berserk v01 c003 (2003) [Group]", "Berserk", 3)
        check("Solo Leveling 7", "Solo Leveling", 7)
        check("Oneshot", "Oneshot", nil)
    }

    func testFilesOfASeriesAreItsChapters() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let library = LibraryStore(folder: folder.appendingPathComponent("library"))
        await library.add([
            try archive("Blame - Chapter 2.cbz", in: folder),
            try archive("whatever.zip", in: folder, info: "<ComicInfo><Series>Blame</Series><Number>10</Number><Writer>Nihei &amp; Co</Writer></ComicInfo>"),
        ])
        XCTAssertNil(library.problem)
        XCTAssertEqual(library.items.map(\.title), ["Blame"])
        XCTAssertEqual(library.items[0].author, "Nihei & Co")
        XCTAssertEqual(library.chapters(of: library.items[0]).map(\.number), [10, 2])
        let file = try MangaFile(url: folder.appendingPathComponent("library/Manga/Blame/Blame - Chapter 2.cbz"))
        XCTAssertEqual(file.count, 3)
        XCTAssertEqual(file.ratios(), [2, 2, 2])
        XCTAssertNotNil(file.image(0, width: 100))
        library.open(library.items[0])
        XCTAssertEqual(library.opened?.chapter.number, 2)
    }

    func testReadingModesAreThoseOfAndroid() {
        XCTAssertNil(MangaMode(flags: 0))
        XCTAssertEqual(MangaMode(flags: 0x12), .rightToLeft)
        XCTAssertEqual(MangaMode.strip.applied(to: 0x12), 0x14)
    }

    func testNewestUpdate() throws {
        let data = Data(#"[{"tag_name":"v9.0","html_url":"https://x/9"},{"tag_name":"ios-0.22.0","html_url":"https://x/a"},{"tag_name":"ios-0.22.10","html_url":"https://x/b"},{"tag_name":"ios-0.22.9","html_url":"https://x/c"}]"#.utf8)
        XCTAssertEqual(try AppUpdate.newest(in: data, after: "0.22.0")?.version, "0.22.10")
        XCTAssertNil(try AppUpdate.newest(in: data, after: "0.22.10"))
    }

    func testFindsWordsInABook() throws {
        let text = TextSearch.text(of: "<p>It’s a\n<b>dark</b> night 🌙</p><p>A Dark  night</p>")
        let found = TextSearch.find(0, text, try XCTUnwrap(TextSearch.pattern("dark night")), limit: 9)
        XCTAssertEqual(found.count, 2)
        XCTAssertEqual((text as NSString).substring(with: NSRange(location: found[1].start, length: found[1].end - found[1].start)), "Dark  night")
        XCTAssertEqual(TextSearch.find(0, text, try XCTUnwrap(TextSearch.pattern("it's")), limit: 9).count, 1)
        XCTAssertNil(TextSearch.pattern("  "))
    }
}
