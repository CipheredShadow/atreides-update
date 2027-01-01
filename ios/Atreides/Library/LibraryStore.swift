import PDFKit
import SwiftUI

/// What is open in a reader.
struct OpenChapter: Identifiable, Equatable {
    let item: LibraryItem
    let chapter: Chapter
    var id: Int64 { chapter.id }
}

/// The library as the screens show it. Everything is kept in `database`.
@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var items: [LibraryItem] = []
    @Published private(set) var highlights: [Highlight] = []
    @Published private(set) var categories: [Category] = []
    @Published private(set) var categoriesByItem: [Int64: Set<Int64>] = [:]
    @Published private(set) var activity = ReadingActivity()
    @Published var opened: OpenChapter?
    @Published var problem: String?

    /// Called with the id of a title once more of it was read.
    var onRead: (Int64) -> Void = { _ in }

    let database: LibraryDatabase
    let folder: URL
    private var covers: URL { folder.appendingPathComponent("Covers") }

    /// Those being read, the last opened first.
    var reading: [LibraryItem] {
        items.filter(\.isReading).sorted { ($0.openedAt ?? .distantPast) > ($1.openedAt ?? .distantPast) }
    }

    init(folder: URL = .applicationSupportDirectory.appendingPathComponent("Atreides")) {
        self.folder = folder
        for name in ["Books", "Covers"] {
            try? FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        do {
            database = try LibraryDatabase(url: folder.appendingPathComponent("library.db"))
        } catch {
            // The file stays as it is, and the user sees why nothing is shown
            guard let empty = try? LibraryDatabase(url: nil) else { fatalError("\(error)") }
            database = empty
            problem = "The library can't be opened. \(error.localizedDescription)"
        }
        attempt { try moveLegacyLibrary() }
        reload()
    }

    private func moveLegacyLibrary() throws {
        let file = folder.appendingPathComponent("library.json")
        guard let data = try? Data(contentsOf: file) else { return }
        try JSONDecoder().decode(LegacyLibrary.self, from: data).move(to: database, covers: covers)
        try FileManager.default.moveItem(at: file, to: folder.appendingPathComponent("library-0.1.0.json"))
    }

    func reload() {
        attempt {
            items = try database.library()
            highlights = try database.highlights()
            categories = try database.categories()
            categoriesByItem = try database.categoriesByItem()
            activity = ReadingActivity(sessions: try database.sessions())
        }
    }

    /// Shows what changed about one title.
    func refresh(_ id: Int64) {
        attempt {
            let item = try database.item(id).flatMap { $0.addedAt == nil ? nil : $0 }
            if let index = items.firstIndex(where: { $0.id == id }) {
                if let item { items[index] = item } else { items.remove(at: index) }
            } else if let item {
                items.append(item)
            }
        }
    }

    /// Tells the user what went wrong instead of stopping.
    @discardableResult
    func attempt<T>(_ body: () throws -> T) -> T? {
        do {
            return try body()
        } catch {
            problem = error.localizedDescription
            return nil
        }
    }

    // MARK: Titles

    func item(_ id: Int64) -> LibraryItem? { items.first { $0.id == id } ?? (try? database.item(id)) }

    func update(_ id: Int64, _ change: (inout LibraryItem) -> Void) {
        attempt {
            guard var item = try database.item(id) else { return }
            change(&item)
            try database.update(item)
        }
        refresh(id)
    }

    func setInLibrary(_ isInLibrary: Bool, _ item: LibraryItem) { update(item.id) { $0.addedAt = isInLibrary ? Date() : nil } }

    /// A file goes with its title. Everything else is only taken out of the library, and can be added again.
    func remove(_ item: LibraryItem) {
        if item.sourceId == SourceId.device || item.sourceId == SourceId.files {
            attempt { try database.delete(item.id) }
            try? FileManager.default.removeItem(at: url(of: item))
            try? FileManager.default.removeItem(at: coverURL(of: item))
            items.removeAll { $0.id == item.id }
            highlights.removeAll { $0.itemId == item.id }
        } else {
            setInLibrary(false, item)
        }
    }

    func url(of item: LibraryItem) -> URL { folder.appendingPathComponent("Books/\(item.url)") }
    func coverURL(of item: LibraryItem) -> URL { covers.appendingPathComponent("\(item.id)") }

    // MARK: Chapters

    func chapters(of item: LibraryItem) -> [Chapter] { attempt { try database.chapters(of: item.id) } ?? [] }

    /// The chapter to go on with: the one that was left, or else the first that wasn't read.
    func nextChapter(of item: LibraryItem) -> Chapter? {
        let inOrder = Array(chapters(of: item).reversed())
        return inOrder.first { !$0.isRead } ?? inOrder.last
    }

    func open(_ item: LibraryItem) {
        guard let chapter = nextChapter(of: item) else {
            problem = "“\(item.title)” has no chapters yet."
            return
        }
        open(chapter, of: item)
    }

    func open(_ chapter: Chapter, of item: LibraryItem) {
        addReadingStart(chapter)
        opened = OpenChapter(item: self.item(item.id) ?? item, chapter: chapter)
    }

    func addReadingStart(_ chapter: Chapter) {
        if !isIncognito { attempt { try database.addHistory(chapter, at: Date()) } }
        refresh(chapter.itemId)
    }

    var isIncognito: Bool { UserDefaults.standard.bool(forKey: "incognito") }

    /// - Parameter isRead: whether this finishes the chapter.
    func setPlace(_ place: Int, isRead: Bool, of chapter: Chapter) {
        guard !isIncognito else { return }
        attempt { try database.setPlace(place, isRead: isRead, of: chapter.id) }
        refresh(chapter.itemId)
        if isRead { onRead(chapter.itemId) }
    }

    func setRead(_ isRead: Bool, _ chapters: [Chapter]) {
        guard let item = chapters.first?.itemId else { return }
        attempt { try database.setRead(isRead, of: chapters.map(\.id)) }
        refresh(item)
        if isRead { onRead(item) }
    }

    func setFinished(_ isFinished: Bool, _ item: LibraryItem) { setRead(isFinished, chapters(of: item)) }

    // MARK: Files

    func add(_ urls: [URL]) async {
        for url in urls {
            do {
                try await add(url)
            } catch {
                problem = "\(url.lastPathComponent): \(error.localizedDescription)"
            }
        }
    }

    private func add(_ url: URL) async throws {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        let copy = free(url.lastPathComponent, in: folder.appendingPathComponent("Books"))
        try FileManager.default.copyItem(at: url, to: copy)
        do {
            let book = try await Task.detached { try BookFile.read(copy) }.value
            var item = LibraryItem(sourceId: SourceId.device, url: copy.lastPathComponent, title: book.title)
            item.type = .book
            item.addedAt = Date()
            try keep(item, as: book)
        } catch {
            try? FileManager.default.removeItem(at: copy)
            throw error
        }
    }

    /// Keeps what a book tells about itself, and the one chapter it has.
    @discardableResult
    func keep(_ item: LibraryItem, as book: BookFile) throws -> LibraryItem {
        var kept = try database.keep(item)
        kept.title = book.title
        kept.author = book.author
        kept.summary = book.summary
        kept.pageCount = book.pageCount
        kept.status = 2
        kept.isInitialized = true
        kept.addedAt = kept.addedAt ?? item.addedAt
        try database.update(kept)
        let name = (item.url as NSString).pathExtension.uppercased()
        try database.sync([Chapter(url: item.url, name: name, number: 1)], of: kept.id)
        if let cover = book.cover { try? cover.write(to: coverURL(of: kept)) }
        refresh(kept.id)
        return kept
    }

    private func free(_ name: String, in folder: URL) -> URL {
        let base = (name as NSString).deletingPathExtension
        let type = (name as NSString).pathExtension
        var url = folder.appendingPathComponent(name)
        var number = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base) \(number).\(type)")
            number += 1
        }
        return url
    }

    /// Books put into the app's folder from a computer or the Files app.
    func addWaitingFiles() async {
        let files = (try? FileManager.default.contentsOfDirectory(at: .documentsDirectory, includingPropertiesForKeys: nil)) ?? []
        for file in files where BookFile.types.contains(file.pathExtension.lowercased()) {
            do {
                try await add(file)
                try FileManager.default.removeItem(at: file)
            } catch {
                problem = "\(file.lastPathComponent): \(error.localizedDescription)"
            }
        }
    }

    // MARK: Highlights

    func save(_ highlight: Highlight) -> Highlight {
        let saved = attempt { try database.save(highlight) } ?? highlight
        if let index = highlights.firstIndex(where: { $0.id == saved.id }) { highlights[index] = saved } else { highlights.append(saved) }
        return saved
    }

    func remove(_ highlight: Highlight) {
        attempt { try database.deleteHighlight(highlight.id) }
        highlights.removeAll { $0.id == highlight.id }
    }

    // MARK: Categories

    func addCategory(_ name: String) {
        attempt { try database.addCategory(name) }
        reload()
    }

    func save(_ categories: [Category]) {
        attempt { try database.save(categories) }
        reload()
    }

    func setCategories(_ ids: Set<Int64>, of item: LibraryItem) {
        attempt { try database.setCategories(ids, of: item.id) }
        categoriesByItem[item.id] = ids
    }

    // MARK: Reading time

    func addReadingTime(_ seconds: Int, of chapter: Chapter) {
        guard seconds > 0, !isIncognito else { return }
        let session = ReadingSession(itemId: chapter.itemId, readAt: Date(), seconds: seconds)
        attempt {
            try database.addSession(session)
            try database.addHistory(chapter, at: Date(), seconds: seconds)
        }
        activity.add(session)
        // How far into a book the user got, once they leave it
        onRead(chapter.itemId)
    }
}

/// What a book says about itself.
struct BookFile: Sendable {
    struct Unreadable: LocalizedError {
        let errorDescription: String?
    }

    static let types = ["epub", "pdf"]

    var title: String
    var author: String?
    var summary: String?
    var pageCount: Int?
    var cover: Data?

    /// - Parameter name: what to call it if it doesn't say.
    static func read(_ url: URL, name: String? = nil) throws -> BookFile {
        let name = name ?? url.deletingPathExtension().lastPathComponent
        switch url.pathExtension.lowercased() {
        case "epub":
            let book = try EpubText(url: url)
            guard !book.sections.isEmpty else { throw Unreadable(errorDescription: "This EPUB has no text that Atreides can read.") }
            return BookFile(title: book.title ?? name, author: book.author, summary: book.summary, cover: try? book.coverPath().flatMap(book.data))
        case "pdf":
            guard let document = PDFDocument(url: url) else { throw Unreadable(errorDescription: "This PDF is damaged.") }
            guard !document.isLocked else { throw Unreadable(errorDescription: "This PDF is locked with a password, so Atreides can't open it.") }
            func attribute(_ key: PDFDocumentAttribute) -> String? {
                (document.documentAttributes?[key] as? String).flatMap { $0.isBlank ? nil : $0 }
            }
            let cover = document.page(at: 0)?.thumbnail(of: CGSize(width: 480, height: 720), for: .cropBox).jpegData(compressionQuality: 0.85)
            return BookFile(
                title: attribute(.titleAttribute) ?? name, author: attribute(.authorAttribute), pageCount: document.pageCount, cover: cover
            )
        default:
            throw Unreadable(errorDescription: "Atreides opens EPUB and PDF files.")
        }
    }
}
