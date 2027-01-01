import Foundation

/// A part of a text, which is shown as one page.
struct TextSection: Equatable {
    let path: String
    /// Its name in the table of contents, if it has one.
    let title: String?
    /// Its length, to tell how much of the whole it is.
    let size: Int
}

/// What the text reader shows: a book with its parts, or a chapter of a novel.
protocol TextContent: Sendable {
    var sections: [TextSection] { get }

    /// The text with only what is needed to read it.
    func html(of section: Int) throws -> String

    /// An image in the text.
    func resource(at path: String) async -> Data?
}

/// A chapter of a novel, as its site has it.
struct NovelText: TextContent {
    let sections = [TextSection(path: "", title: nil, size: 1)]
    private let body: String
    private let getImage: @Sendable (URL) async -> Data?

    init(html: String, base: String, getImage: @escaping @Sendable (URL) async -> Data?) throws {
        body = try ReaderPage.sanitizeOnline(html, base: base)
        self.getImage = getImage
    }

    func html(of _: Int) -> String { body }

    func resource(at path: String) async -> Data? {
        guard let url = ReaderPage.onlineImage(of: path) else { return nil }
        return await getImage(url)
    }
}
