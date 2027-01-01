import Foundation

/// The library of version 0.1.0, which was one file.
struct LegacyLibrary: Decodable {
    struct Item: Decodable {
        var id: UUID
        var type: String
        var title: String
        var author: String?
        var summary: String?
        var file: String
        var progress: Int
        var pageCount: Int?
        var addedAt: Date
        var openedAt: Date?
        var finishedAt: Date?
        var rating: Double?
    }

    struct Mark: Decodable {
        var itemId: UUID
        var section: Int
        var start: Int
        var end: Int
        var quote: String
        var note: String
        var tint: String
        var chapter: String
        var createdAt: Date
    }

    var items: [Item]
    var highlights: [Mark]
    var readingTime: [String: Int]

    /// - Parameter covers: where covers are kept, by the id of the title.
    func move(to library: LibraryDatabase, covers: URL) throws {
        var renamed: [(URL, URL)] = []
        try library.database.transaction {
            var moved: [UUID: (item: Int64, chapter: Int64)] = [:]
            for old in items {
                var item = LibraryItem(sourceId: SourceId.device, url: old.file, title: old.title, author: old.author, summary: old.summary)
                item.type = ["manga": .manga, "novel": .novel][old.type] ?? .book
                item.addedAt = old.addedAt
                item.status = 2
                item.isInitialized = true
                item.pageCount = old.pageCount
                item.halfStars = old.rating.map { Int($0 * 2) }
                let id = try library.keep(item).id
                var copy = Chapter(itemId: id, url: old.file, name: (old.file as NSString).pathExtension.uppercased(), number: 1)
                copy.isRead = old.finishedAt != nil
                copy.lastPlace = old.progress
                copy.fetchedAt = old.addedAt
                copy.id = try library.insert(copy)
                if let openedAt = old.openedAt { try library.addHistory(copy, at: openedAt) }
                moved[old.id] = (id, copy.id)
                renamed.append((covers.appendingPathComponent(old.id.uuidString), covers.appendingPathComponent("\(id)")))
            }
            for old in highlights {
                guard let owner = moved[old.itemId] else { continue }
                let tints: [String: Highlight.Tint] = ["green": .leaf, "blue": .sky, "rose": .rose]
                _ = try library.save(Highlight(
                    itemId: owner.item, chapterId: owner.chapter, section: old.section, start: old.start, end: old.end, quote: old.quote,
                    note: old.note, tint: tints[old.tint] ?? .amber, place: old.chapter, createdAt: old.createdAt
                ))
            }
            let days = DateFormatter()
            days.locale = Locale(identifier: "en_US_POSIX")
            days.dateFormat = "yyyy-MM-dd"
            for (day, seconds) in readingTime {
                guard let date = days.date(from: day) else { continue }
                try library.addSession(ReadingSession(readAt: date.addingTimeInterval(43_200), seconds: seconds))
            }
        }
        for (old, new) in renamed { try? FileManager.default.moveItem(at: old, to: new) }
    }
}
