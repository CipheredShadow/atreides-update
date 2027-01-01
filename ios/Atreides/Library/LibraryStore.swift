import PDFKit
import SwiftUI

/// The library and everything kept about it, in a file that is replaced as a whole.
@MainActor
final class LibraryStore: ObservableObject {
    private struct Contents: Codable {
        var items: [LibraryItem] = []
        var highlights: [Highlight] = []
        /// Seconds read, by day.
        var readingTime: [String: Int] = [:]
    }

    @Published private var contents: Contents
    @Published var openItem: LibraryItem?
    @Published var problem: String?

    private let folder: URL
    private var file: URL { folder.appendingPathComponent("library.json") }

    var items: [LibraryItem] { contents.items }
    var highlights: [Highlight] { contents.highlights }
    var reading: [LibraryItem] {
        items.filter(\.isReading).sorted { ($0.openedAt ?? .distantPast) > ($1.openedAt ?? .distantPast) }
    }

    init(folder: URL = .applicationSupportDirectory.appendingPathComponent("Atreides")) {
        self.folder = folder
        contents = Contents()
        for name in ["Books", "Covers"] {
            try? FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        guard let data = try? Data(contentsOf: file) else { return }
        do {
            contents = try JSONDecoder().decode(Contents.self, from: data)
        } catch {
            // Kept for a version that can read it, rather than replaced by an empty library
            try? FileManager.default.moveItem(at: file, to: folder.appendingPathComponent("library-\(Int(Date().timeIntervalSince1970)).json"))
        }
    }

    func url(of item: LibraryItem) -> URL { folder.appendingPathComponent("Books/\(item.file)") }
    func coverURL(of item: LibraryItem) -> URL { folder.appendingPathComponent("Covers/\(item.id.uuidString)") }

    func add(_ urls: [URL]) async {
        for url in urls {
            do {
                let isScoped = url.startAccessingSecurityScopedResource()
                defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
                let name = "\(UUID().uuidString).\(url.pathExtension.lowercased())"
                let copy = folder.appendingPathComponent("Books/\(name)")
                try FileManager.default.copyItem(at: url, to: copy)
                do {
                    let (item, cover) = try await Task.detached { try BookFile.read(copy, name: url.deletingPathExtension().lastPathComponent) }.value
                    var added = item
                    if let cover { added.hasCover = (try? cover.write(to: coverURL(of: item))) != nil }
                    contents.items.append(added)
                    save()
                } catch {
                    try? FileManager.default.removeItem(at: copy)
                    throw error
                }
            } catch {
                problem = "\(url.lastPathComponent): \(error.localizedDescription)"
            }
        }
    }

    /// Books put into the app's folder from a computer or the Files app.
    func addWaitingFiles() async {
        let inbox = URL.documentsDirectory
        let files = (try? FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil)) ?? []
        for file in files where ["epub", "pdf"].contains(file.pathExtension.lowercased()) {
            let count = items.count
            await add([file])
            if items.count > count { try? FileManager.default.removeItem(at: file) }
        }
    }

    func open(_ item: LibraryItem) {
        update(item.id) { $0.openedAt = Date() }
        openItem = items.first { $0.id == item.id }
    }

    func update(_ id: UUID, _ change: (inout LibraryItem) -> Void) {
        guard let index = contents.items.firstIndex(where: { $0.id == id }) else { return }
        change(&contents.items[index])
        save()
    }

    func setProgress(_ progress: Int, of id: UUID) {
        update(id) {
            $0.progress = progress
            if progress >= TextProgress.maximum, $0.finishedAt == nil { $0.finishedAt = Date() }
        }
    }

    func remove(_ item: LibraryItem) {
        contents.items.removeAll { $0.id == item.id }
        contents.highlights.removeAll { $0.itemId == item.id }
        save()
        try? FileManager.default.removeItem(at: url(of: item))
        try? FileManager.default.removeItem(at: coverURL(of: item))
    }

    func add(_ highlight: Highlight) -> Highlight {
        var highlight = highlight
        highlight.id = (highlights.map(\.id).max() ?? 0) + 1
        contents.highlights.append(highlight)
        save()
        return highlight
    }

    func update(_ highlight: Highlight) {
        guard let index = contents.highlights.firstIndex(where: { $0.id == highlight.id }) else { return }
        contents.highlights[index] = highlight
        save()
    }

    func remove(_ highlight: Highlight) {
        contents.highlights.removeAll { $0.id == highlight.id }
        save()
    }

    func addReadingTime(_ seconds: Int) {
        guard seconds > 0 else { return }
        contents.readingTime[Self.day(Date()), default: 0] += seconds
        save()
    }

    func minutes(on date: Date) -> Int { (contents.readingTime[Self.day(date)] ?? 0) / 60 }
    var totalMinutes: Int { contents.readingTime.values.reduce(0, +) / 60 }

    /// Days in a row with reading, which today doesn't break while it isn't over.
    var streak: Int {
        var date = Date()
        if contents.readingTime[Self.day(date)] == nil { date = date.addingTimeInterval(-86_400) }
        var days = 0
        while contents.readingTime[Self.day(date)] != nil {
            days += 1
            date = Calendar.current.date(byAdding: .day, value: -1, to: date) ?? .distantPast
        }
        return days
    }

    private static func day(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private func save() {
        do {
            try JSONEncoder().encode(contents).write(to: file, options: .atomic)
        } catch {
            problem = "The library couldn't be saved: \(error.localizedDescription)"
        }
    }
}

enum BookFile {
    struct Unreadable: LocalizedError {
        let errorDescription: String?
    }

    static func read(_ url: URL, name: String) throws -> (LibraryItem, cover: Data?) {
        switch url.pathExtension {
        case "epub":
            let book = try EpubText(url: url)
            guard !book.sections.isEmpty else { throw Unreadable(errorDescription: "This EPUB has no text that Atreides can read.") }
            let item = LibraryItem(title: book.title ?? name, author: book.author, summary: book.summary, format: .epub, file: url.lastPathComponent)
            return (item, try? book.coverPath().flatMap(book.data))
        case "pdf":
            guard let document = PDFDocument(url: url) else { throw Unreadable(errorDescription: "This PDF is damaged.") }
            guard !document.isLocked else { throw Unreadable(errorDescription: "This PDF is locked with a password, so Atreides can't open it.") }
            let title = (document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String).flatMap { $0.isBlank ? nil : $0 }
            let author = (document.documentAttributes?[PDFDocumentAttribute.authorAttribute] as? String).flatMap { $0.isBlank ? nil : $0 }
            var item = LibraryItem(title: title ?? name, author: author, format: .pdf, file: url.lastPathComponent)
            item.pageCount = document.pageCount
            let cover = document.page(at: 0)?.thumbnail(of: CGSize(width: 480, height: 720), for: .cropBox).jpegData(compressionQuality: 0.85)
            return (item, cover)
        default:
            throw Unreadable(errorDescription: "Atreides opens EPUB and PDF files.")
        }
    }
}
