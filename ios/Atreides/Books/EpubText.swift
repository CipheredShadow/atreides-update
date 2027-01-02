import Foundation
import SwiftSoup
import ZIPFoundation

/// Reads the text of an EPUB, one spine item at a time. Follows `EpubText.kt`.
final class EpubText: TextContent, @unchecked Sendable {
    typealias Section = TextSection

    private let archive: Archive
    private let packagePath: String
    private let package: Document
    private let items: [String: Element]

    let title: String?
    let author: String?
    let summary: String?
    private(set) lazy var sections: [Section] = (try? readSections()) ?? []

    init(url: URL) throws {
        archive = try Archive(url: url, accessMode: .read)
        let container = try Self.data("META-INF/container.xml", in: archive).map(Self.xml)
        packagePath = try container?.select("rootfile[full-path]").first()?.attr("full-path") ?? "OEBPS/content.opf"
        guard let data = try Self.data(packagePath, in: archive) else { throw CocoaError(.fileReadCorruptFile) }
        let package = try Self.xml(data)
        self.package = package
        let manifest = try package.select("manifest > item").array()
        items = Dictionary(try manifest.map { (try $0.attr("id"), $0) }, uniquingKeysWith: { first, _ in first })

        func metadata(_ tag: String) throws -> [String] {
            try package.getElementsByTag(tag).array().map { try $0.text() }.filter { !$0.isBlank }
        }
        title = try metadata("dc:title").first
        let authors = try metadata("dc:creator").joined(separator: ", ")
        author = authors.isEmpty ? nil : authors
        // Often holds html, written as text
        summary = try metadata("dc:description").first.map { try SwiftSoup.parse($0).text() }
    }

    /// The archive has one position to read from.
    private let lock = NSRecursiveLock()

    func data(at path: String) -> Data? { lock.withLock { try? Self.data(path, in: archive) } }

    func resource(at path: String) async -> Data? { data(at: path) }

    func html(of section: Int) throws -> String {
        let path = sections[section].path
        return try document(at: path).map { try ReaderPage.sanitize($0, path: path) } ?? ""
    }

    func document(at path: String) throws -> Document? {
        try data(at: path).map { try SwiftSoup.parse(Self.text($0)) }
    }

    /// The path of the image to show for the book, if it has any near its start.
    func coverPath() throws -> String? {
        let coverId = try package.select("meta[name=cover]").first()?.attr("content")
        let all = Array(items.values)
        let item = try all.first { try $0.properties.contains("cover-image") }
            ?? coverId.flatMap { items[$0] }.flatMap { try $0.isImage ? $0 : nil }
            ?? all.first { try $0.isImage && $0.attr("id").localizedCaseInsensitiveContains("cover") }
        if let item { return Self.resolve(packagePath, try item.attr("href")) }
        for section in sections.prefix(3) {
            guard let image = try document(at: section.path)?.select("img[src], image").first() else { continue }
            let source = try ["src", "xlink:href", "href"].map { try image.attr($0) }.first { !$0.isEmpty }
            if let source, !source.hasPrefix("data:") { return Self.resolve(section.path, source) }
        }
        return nil
    }

    private func readSections() throws -> [Section] {
        let titles = try readTitles()
        let paths = try package.select("spine > itemref").array()
            .compactMap { items[try $0.attr("idref")] }
            .filter { ["application/xhtml+xml", "text/html"].contains(try $0.attr("media-type")) }
            .map { Self.resolve(packagePath, try $0.attr("href")) }
        // A web novel can have thousands of them, so they are read in the order they are stored
        let wanted = Set(paths)
        var found: [String: Section] = [:]
        for entry in archive where wanted.contains(entry.path) {
            guard let data = try? Self.data(of: entry, in: archive) else { continue }
            found[entry.path] = Section(path: entry.path, title: titles[entry.path] ?? Self.heading(in: data), size: data.count)
        }
        return paths.compactMap { found[$0] }
    }

    private func readTitles() throws -> [String: String] {
        var entries: [(String, String)] = []
        if let nav = try items.values.first(where: { try $0.properties.contains("nav") }) {
            let path = Self.resolve(packagePath, try nav.attr("href"))
            let lists = try document(at: path)?.select("nav").array() ?? []
            let list = try lists.first { try $0.attr("epub:type") == "toc" } ?? lists.first
            entries = try list?.select("a[href]").array().map { (Self.resolve(path, try $0.attr("href")), try $0.text()) } ?? []
        }
        if entries.isEmpty, let id = try package.select("spine").first()?.attr("toc"), let item = items[id] {
            let path = Self.resolve(packagePath, try item.attr("href"))
            entries = try data(at: path).map(Self.xml)?.select("navPoint").array().compactMap { point in
                guard let source = try point.select("content").first()?.attr("src") else { return nil }
                return (Self.resolve(path, source), try point.select("navLabel > text").first()?.text() ?? "")
            } ?? []
        }
        // The first entry of a file names it, later ones are headings inside it
        return Dictionary(entries.filter { !$0.1.isBlank }, uniquingKeysWith: { first, _ in first })
    }

    /// Some books have no contents, or leave out parts of them.
    private static func heading(in data: Data) -> String? {
        let html = text(data)
        guard let match = html.range(of: #"(?is)<h([1-3])\b[^>]*>.*?</h\1>"#, options: .regularExpression),
              let heading = try? SwiftSoup.parseBodyFragment(String(html[match])).text(),
              !heading.isBlank, heading.count <= 80
        else { return nil }
        return heading
    }

    /// The path in the EPUB that `href` points to from the file at `from`, without its fragment.
    static func resolve(_ from: String, _ href: String) -> String {
        let link = href.prefix { $0 != "#" }
        let target = link.removingPercentEncoding ?? String(link)
        if target.isEmpty { return from }
        var parts = target.hasPrefix("/") ? [] : from.split(separator: "/", omittingEmptySubsequences: false).dropLast().map(String.init)
        for part in target.split(separator: "/") {
            switch part {
            case ".": break
            case "..": _ = parts.popLast()
            default: parts.append(String(part))
            }
        }
        return parts.joined(separator: "/")
    }

    private static func data(_ path: String, in archive: Archive) throws -> Data? {
        try archive[path].map { try data(of: $0, in: archive) }
    }

    private static func data(of entry: Entry, in archive: Archive) throws -> Data {
        var data = Data()
        _ = try archive.extract(entry) { data.append($0) }
        return data
    }

    static func text(_ data: Data) -> String {
        let text = String(data: data, encoding: .utf8)
            ?? (data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) ? String(data: data, encoding: .utf16) : nil)
            ?? String(data: data, encoding: .windowsCP1252)
            ?? String(decoding: data, as: UTF8.self)
        return text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
    }

    private static func xml(_ data: Data) throws -> Document {
        let document = try SwiftSoup.parse(text(data), "", Parser.xmlParser())
        // Some books write every tag with the prefix of its namespace, such as opf:item for item
        let root = document.children().first()?.tagName() ?? ""
        if let colon = root.firstIndex(of: ":") {
            let prefix = root[...colon]
            for element in try document.getAllElements().array() where element.tagName().hasPrefix(prefix) {
                try element.tagName(String(element.tagName().dropFirst(prefix.count)))
            }
        }
        return document
    }
}

private extension Element {
    var properties: [Substring] { get throws { try attr("properties").split(separator: " ") } }
    var isImage: Bool { get throws { try attr("media-type").hasPrefix("image/") } }
}

extension String {
    var isBlank: Bool { allSatisfy(\.isWhitespace) }
}
