import Foundation
import ImageIO
import UIKit
import ZIPFoundation

/// The pages in a CBZ or ZIP file.
final class MangaFile: @unchecked Sendable {
    private static let images: Set = ["jpg", "jpeg", "png", "webp", "gif", "avif", "heic", "bmp"]
    static let types = ["cbz", "zip"]

    /// What a file says about itself, in the form that ComicRack made common.
    struct Info: Equatable {
        var series: String?
        var title: String?
        var number: Double?
        var summary: String?
        var author: String?
        var artist: String?
        var genres: [String] = []
    }

    private let archive: Archive
    private let pages: [Entry]
    private let lock = NSLock()

    init(url: URL) throws {
        guard let archive = Archive(url: url, accessMode: .read) else { throw BookFile.Unreadable(errorDescription: "This file is damaged.") }
        self.archive = archive
        pages = archive.filter { entry in
            let path = entry.path
            return entry.type == .file && Self.images.contains((path as NSString).pathExtension.lowercased()) && !path.contains("__MACOSX") && !(path as NSString).lastPathComponent.hasPrefix(".")
        }.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        guard !pages.isEmpty else { throw BookFile.Unreadable(errorDescription: "This file has no pictures in it.") }
    }

    var count: Int { pages.count }

    private func read(_ entry: Entry) throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        var data = Data()
        _ = try archive.extract(entry) { data.append($0) }
        return data
    }

    func data(_ page: Int) throws -> Data { try read(pages[page]) }

    /// - Parameter width: in pixels, so that a page larger than the screen doesn't fill the memory.
    func image(_ page: Int, width: CGFloat) -> UIImage? {
        guard let data = try? data(page), let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let size = Self.size(of: source) ?? CGSize(width: width, height: width)
        let longest = max(size.width, size.height) * min(width / max(size.width, 1), 1)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: longest,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) } ?? UIImage(data: data)
    }

    private static func size(of source: CGImageSource) -> CGSize? {
        guard let values = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = values[kCGImagePropertyPixelWidth] as? Double, let height = values[kCGImagePropertyPixelHeight] as? Double
        else { return nil }
        return CGSize(width: width, height: height)
    }

    /// The height of each page for a width of 1, so that a strip has its full length before the pictures are there.
    func ratios() -> [CGFloat] {
        pages.map { entry in
            guard let data = try? read(entry), let source = CGImageSourceCreateWithData(data as CFData, nil), let size = Self.size(of: source), size.width > 0 else { return 1.4 }
            return size.height / size.width
        }
    }

    var info: Info {
        guard let entry = archive.first(where: { ($0.path as NSString).lastPathComponent == "ComicInfo.xml" }), let data = try? read(entry) else { return Info() }
        return ComicInfoParser.read(data)
    }

    /// The name of the series and the number of the chapter in the name of a file, such as "Blame! - Chapter 12".
    static func parts(of name: String) -> (series: String, number: Double?) {
        let pattern = #"^(.*?)[\s_\-–,]*(?:\b(?:vol(?:ume)?|v)\.?\s*\d+(?:\.\d+)?[\s_\-–,]*)?(?:\b(?:chapter|chap|ch|c|episode|ep)\.?\s*|#|[\s_]|\b(?:vol(?:ume)?|v)\.?\s*)(\d+(?:\.\d+)?)\s*(?:[\(\[].*)?$"#
        let range = NSRange(name.startIndex..., in: name)
        guard let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive), let match = expression.firstMatch(in: name, range: range),
              let series = Range(match.range(at: 1), in: name), let number = Range(match.range(at: 2), in: name), !name[series].trimmingCharacters(in: .whitespaces).isEmpty
        else { return (name, nil) }
        return (String(name[series]).trimmingCharacters(in: .whitespaces), Double(name[number]))
    }
}

private final class ComicInfoParser: NSObject, XMLParserDelegate {
    private var values: [String: String] = [:]
    private var text = ""

    static func read(_ data: Data) -> MangaFile.Info {
        let reader = ComicInfoParser()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        parser.parse()
        func value(_ name: String) -> String? { reader.values[name].flatMap { $0.isBlank ? nil : $0 } }
        return .init(
            series: value("Series"), title: value("Title"), number: value("Number").flatMap(Double.init), summary: value("Summary"), author: value("Writer"),
            artist: value("Penciller"), genres: (value("Genre") ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        )
    }

    func parser(_: XMLParser, didStartElement _: String, namespaceURI _: String?, qualifiedName _: String?, attributes _: [String: String]) { text = "" }
    func parser(_: XMLParser, foundCharacters string: String) { text += string }
    func parser(_: XMLParser, didEndElement name: String, namespaceURI _: String?, qualifiedName _: String?) {
        values[name] = text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
