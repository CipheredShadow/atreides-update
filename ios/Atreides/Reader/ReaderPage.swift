// Adapted from https://github.com/lnreader/lnreader
// Copyright (c) 2021 Rajarshee Chatterjee, MIT
import Foundation
import SwiftSoup

/// Builds the page the text reader shows. Nothing of a book runs or loads from the network in it.
enum ReaderPage {
    static let scheme = "atreides-book"
    static let base = "\(scheme)://book/"
    static let fontPath = "app-font/literata.ttf"

    static func url(of path: String) -> String {
        base + path.split(separator: "/").map { $0.addingPercentEncoding(withAllowedCharacters: .pathPart) ?? String($0) }
            .joined(separator: "/")
    }

    static func path(of url: URL) -> String? {
        url.scheme == scheme ? EpubText.resolve("", String(url.absoluteString.dropFirst(base.count))) : nil
    }

    private static let onlineImages = "online-images/"
    static let lazySources = ["data-src", "data-lazy-src", "data-original"]

    /// The body of the file at `path`, with only what is needed to read it.
    static func sanitize(_ document: Document, path: String) throws -> String {
        try sanitize(
            document,
            image: { url(of: EpubText.resolve(path, try $0.attr("src"))) },
            link: { link in
                let target = try link.attr("href")
                let fragment = target.firstIndex(of: "#").map { String(target[$0...]) } ?? ""
                return url(of: EpubText.resolve(path, target)) + fragment
            }
        )
    }

    /// The body of a chapter from a site. Its images still go through the app.
    static func sanitizeOnline(_ html: String, base: String) throws -> String {
        let document = try SwiftSoup.parse(html, base)
        for image in try document.select("img").array() { try image.attr("src", source(of: image)) }
        return try sanitize(
            document,
            image: { url(of: onlineImages + Data(try $0.absUrl("src").utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_")) },
            link: { try $0.absUrl("href") }
        )
    }

    /// Sites that load images as they scroll into view have a placeholder where the address belongs.
    static func source(of image: Element) throws -> String {
        try (lazySources + ["src"]).map { try image.attr($0).trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? ""
    }

    static func onlineImage(of path: String) -> URL? {
        guard path.hasPrefix(onlineImages) else { return nil }
        let encoded = path.dropFirst(onlineImages.count).replacingOccurrences(of: "_", with: "/")
        return Data(base64Encoded: encoded).flatMap { URL(string: String(decoding: $0, as: UTF8.self)) }
    }

    private static func sanitize(
        _ document: Document, image resolveImage: (Element) throws -> String, link resolveLink: (Element) throws -> String
    ) throws -> String {
        // Covers are often an image inside an svg, which can also hold scripts
        for svg in try document.select("svg").array() {
            for image in try svg.select("image").array() {
                let source = try image.attr("xlink:href").isEmpty ? image.attr("href") : image.attr("xlink:href")
                let replacement = Element(try Tag.valueOf("img"), "")
                try replacement.attr("src", source)
                try svg.before(replacement)
            }
            try svg.remove()
        }
        for image in try document.select("img[src]").array() {
            let source = try image.attr("src")
            if !source.hasPrefix("data:") { try image.attr("src", resolveImage(image)) }
        }
        for link in try document.select("a[href]").array() {
            let target = try link.attr("href")
            if target.range(of: "^[a-zA-Z][a-zA-Z0-9+.-]*:", options: .regularExpression) != nil { continue }
            try link.attr("href", resolveLink(link))
        }
        let settings = OutputSettings().prettyPrint(pretty: false)
        let html = try document.body()?.html() ?? ""
        let clean = try SwiftSoup.parseBodyFragment(SwiftSoup.clean(html, base, allowed(), settings) ?? "")
        clean.outputSettings(settings)
        try separateBlocks(clean)
        return try clean.body()?.html() ?? ""
    }

    /// Without white space between them, the last word of a paragraph and the first of the next would be found as one.
    private static func separateBlocks(_ document: Document) throws {
        for element in try document.body()?.select("*").array() ?? [] where element.isBlock() || element.tagName() == "br" {
            guard element.tagName() != "body", let next = element.nextSibling() else { continue }
            if let text = next as? TextNode, text.getWholeText().first?.isWhitespace == true { continue }
            _ = try element.after(TextNode("\n", ""))
        }
    }

    static func html(body: String, style: String, fraction: Double, anchor: String?, found: TextMatch? = nil, hasNext: Bool) -> String {
        let nonce = UUID().uuidString
        let next = hasNext ? "<button id=\"reader-next\">Next chapter</button>" : ""
        return """
        <!DOCTYPE html>
        <html style="\(escape(style))">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src \(scheme): data:; font-src \(scheme):; style-src 'unsafe-inline'; script-src 'nonce-\(nonce)'">
        <style>\(css)</style>
        </head>
        <body data-fraction="\(fraction)" data-anchor="\(escape(anchor ?? ""))" data-found="\(found.map { "\($0.start),\($0.end)" } ?? "")">
        <main>\(body)</main>
        \(next)
        <script nonce="\(nonce)">\(script)</script>
        </body>
        </html>
        """
    }

    static let css = resource("reader", "css")
    static let script = resource("reader", "js")

    private static func resource(_ name: String, _ type: String) -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: type) else { return "" }
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func allowed() throws -> Whitelist {
        try Whitelist.relaxed()
            .addTags(
                "article", "aside", "bdi", "bdo", "center", "del", "details", "figcaption", "figure", "footer", "header",
                "hr", "ins", "kbd", "main", "mark", "rp", "rt", "ruby", "s", "samp", "section", "summary", "time", "tt",
                "var", "wbr"
            )
            .addAttributes(":all", "class", "dir", "id", "lang", "title")
            .addAttributes("ol", "reversed", "start", "type")
            .addAttributes("li", "value")
            .addAttributes("p", "align")
            .addAttributes("td", "align", "valign")
            .addAttributes("th", "align", "valign")
            .addProtocols("img", "src", "data", scheme)
            .addProtocols("a", "href", "http", "https", scheme)
    }
}

private extension CharacterSet {
    static let pathPart = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
}
