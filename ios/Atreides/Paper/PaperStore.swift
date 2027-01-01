import SwiftUI

/// Time spent with a paper book. It goes by the clock and not by whether the app is open, since the phone is put away for it.
struct PaperSession: Codable, Equatable {
    var itemId: Int64
    var runningSince: Date?
    var secondsBefore = 0.0

    func elapsed(_ now: Date = Date()) -> Double {
        // The clock can be set back while it runs
        secondsBefore + max(runningSince.map { now.timeIntervalSince($0) } ?? 0, 0)
    }

    mutating func pause(_ now: Date = Date()) {
        secondsBefore = elapsed(now)
        runningSince = nil
    }

    mutating func resume(_ now: Date = Date()) { runningSince = runningSince ?? now }
}

/// Pages of a paper book as reading progress.
enum PaperPages {
    /// Rounded up, so that `page(at:)` gives the same page back.
    static func progress(of page: Int, count: Int) -> Int {
        page >= count ? TextProgress.maximum : (max(page, 0) * TextProgress.maximum + count - 1) / count
    }

    static func page(at progress: Int, count: Int) -> Int { min(max(progress, 0), TextProgress.maximum) * count / TextProgress.maximum }
}

/// Published books that are read on paper. An entry has one chapter, the copy the reader holds.
@MainActor
final class PaperStore: ObservableObject {
    enum Importing: Equatable { case no, running(done: Int, total: Int), done(added: Int, skipped: Int), failed(String) }

    @Published private(set) var session: PaperSession? { didSet { UserDefaults.standard.set(session.flatMap { try? JSONEncoder().encode($0) }, forKey: "paper_session") } }
    @Published private(set) var importing = Importing.no

    let catalogue: OpenLibrary
    private let library: LibraryStore
    private let pause: UInt64

    init(library: LibraryStore, catalogue: OpenLibrary = OpenLibrary(), pause: UInt64 = 1_000_000_000) {
        self.library = library
        self.catalogue = catalogue
        self.pause = pause
        session = UserDefaults.standard.data(forKey: "paper_session").flatMap { try? JSONDecoder().decode(PaperSession.self, from: $0) }
    }

    static func byHand(_ title: String, author: String? = nil) -> LibraryItem {
        let name = [title, author].compactMap { $0 }.joined(separator: " ").lowercased()
        var item = LibraryItem(sourceId: SourceId.paper, url: "by-hand/\(name)", title: title)
        item.author = author
        item.status = 2
        item.type = .book
        return item
    }

    /// Keeps the book with the copy that the reader holds.
    @discardableResult
    func keep(_ book: LibraryItem, inLibrary: Bool) throws -> LibraryItem {
        var item = try library.database.keep(book)
        if try library.database.chapters(of: item.id).isEmpty { try library.database.sync([Chapter(url: item.url, name: "Your copy", number: 1)], of: item.id) }
        if inLibrary, item.addedAt == nil {
            item.addedAt = Date()
            try library.database.update(item)
        }
        library.refresh(item.id)
        return item
    }

    func addSummary(to item: LibraryItem) async {
        guard !item.isInitialized, item.url.hasPrefix("/"), let summary = try? await catalogue.summary(of: item.url) else { return }
        library.update(item.id) {
            $0.summary = $0.summary ?? summary
            $0.isInitialized = true
        }
    }

    // MARK: Reading

    func toggleTimer(_ item: LibraryItem) {
        if var current = session, current.itemId == item.id {
            if current.runningSince == nil { current.resume() } else { current.pause() }
            session = current
            return
        }
        // Only one book is read at a time, so what the timer has for another one is kept as read
        if let current = session, let other = library.item(current.itemId), let copy = library.chapters(of: other).first {
            library.addReadingTime(Int(current.elapsed()), of: copy)
        }
        session = PaperSession(itemId: item.id, runningSince: Date())
    }

    func discard() { session = nil }

    func finish(_ item: LibraryItem, page: Int?, minutes: Int) {
        guard let copy = library.chapters(of: item).first else { return }
        if session?.itemId == item.id { session = nil }
        if let page, let count = item.pageCount {
            if page < count, copy.isRead { library.setRead(false, [copy]) }
            library.setPlace(PaperPages.progress(of: page, count: count), isRead: page >= count, of: copy)
        }
        if !library.isIncognito { library.attempt { try library.database.addHistory(copy, at: Date()) } }
        library.addReadingTime(minutes * 60, of: copy)
        library.refresh(item.id)
    }

    // MARK: Lists from Goodreads and StoryGraph

    func importList(_ file: URL) async {
        if case .running = importing { return }
        let isScoped = file.startAccessingSecurityScopedResource()
        let data = try? Data(contentsOf: file)
        if isScoped { file.stopAccessingSecurityScopedResource() }
        guard let data, let books = ListedBook.list(String(decoding: data, as: UTF8.self)) else {
            importing = .failed("This isn't a list from Goodreads or StoryGraph.")
            return
        }
        var owned = library.items.filter { $0.type == .book }.map { BookKey($0.title, $0.author) }
        let missing = books.filter { book in
            let key = BookKey(book.title, book.author)
            guard !owned.contains(where: key.isSameBook) else { return false }
            owned.append(key)
            return true
        }
        importing = .running(done: 0, total: missing.count)
        do {
            for start in stride(from: 0, to: missing.count, by: 30) {
                let batch = missing[start..<min(start + 30, missing.count)]
                let found = try await online { try await catalogue.find(batch.compactMap(\.isbn)) } ?? [:]
                for (offset, book) in batch.enumerated() {
                    var match = book.isbn.flatMap { found[$0] }
                    if match == nil {
                        // What the catalogue asks of apps that make many requests
                        try await Task.sleep(nanoseconds: pause)
                        let title = BookKey.withoutAdditions(book.title)
                        match = try await online { try await catalogue.search("\(title) \(book.author ?? "")", subject: nil, page: 1) }?.docs
                            .first { BookKey($0.title, nil).isSameBook(BookKey(book.title, nil)) }
                    }
                    try add(book, match)
                    importing = .running(done: start + offset + 1, total: missing.count)
                }
            }
            importing = .done(added: missing.count, skipped: books.count - missing.count)
        } catch is URLError {
            // The books that were added by then stay, and the next import goes on with the others
            importing = .failed("There is no connection. Import the list again later to go on with the other books.")
        } catch {
            importing = .failed(error.localizedDescription)
        }
        library.reload()
    }

    /// A book that the catalogue can't look up is still added, with what the list says of it.
    private func online<T>(_ ask: () async throws -> T) async throws -> T? {
        do { return try await ask() } catch let error as URLError { throw error } catch { return nil }
    }

    private func add(_ book: ListedBook, _ found: OpenLibrary.Book?) throws {
        var item = try keep(found?.item ?? Self.byHand(book.title, author: book.author), inLibrary: true)
        item.pageCount = book.pages ?? item.pageCount
        // StoryGraph rates in quarters
        if let stars = book.stars { item.halfStars = min(max(Int((stars * 2).rounded()), 1), 10) }
        if item.notes.isEmpty { item.notes = book.review ?? "" }
        try library.database.update(item)
        guard let copy = try library.database.chapters(of: item.id).first, !copy.isRead else { return }
        switch book.shelf {
        case .read:
            try library.database.setPlace(TextProgress.maximum, isRead: true, of: copy.id)
            if let readOn = book.readOn { try library.database.addHistory(copy, at: readOn) }
        case .reading: try library.database.addHistory(copy, at: Date())
        case .toRead: break
        }
    }
}
