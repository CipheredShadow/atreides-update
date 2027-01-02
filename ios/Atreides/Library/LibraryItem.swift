import Foundation
import SwiftUI

enum ContentType: Int, CaseIterable, Codable {
    case manga, novel, book

    var title: String { ["Manga", "Novels", "Books"][rawValue] }
    var single: String { ["Manga", "Novel", "Book"][rawValue] }
}

/// The ids are those of the same sources on Android, so that backups and Circle files fit both.
enum SourceId {
    static let files: Int64 = 0
    static let device: Int64 = 1
    static let dropbox: Int64 = 2
    static let paper: Int64 = 3
}

/// A manga, novel or book.
struct LibraryItem: Identifiable, Equatable, Hashable {
    var id: Int64 = 0
    var sourceId: Int64
    var url: String
    var title: String
    var author: String?
    var artist: String?
    var summary: String?
    var genres: [String] = []
    var status = 0
    var cover: String?
    var link: String?
    var addedAt: Date?
    var notes = ""
    var type = ContentType.manga
    var chapterFlags = 0
    var readerFlags = 0
    var isInitialized = false
    var updatedAt: Date?
    var pageCount: Int?
    var halfStars: Int?

    var chapterCount = 0
    var readCount = 0
    /// Of the chapter that was opened last, which is the whole book for books.
    var lastPlace = 0
    var openedAt: Date?

    var isFile: Bool { [SourceId.files, SourceId.device, SourceId.dropbox].contains(sourceId) }
    /// Whether its chapters are only to be had through an extension that runs on Android.
    var needsAndroid: Bool { type == .manga && !isFile }
    var isPDF: Bool { url.lowercased().hasSuffix(".pdf") }
    var isFinished: Bool { chapterCount > 0 && readCount == chapterCount }
    var isReading: Bool { openedAt != nil && !isFinished }
    var unreadCount: Int { chapterCount - readCount }

    var percent: Int {
        if isFinished { return 100 }
        guard type == .book else { return chapterCount == 0 ? 0 : readCount * 100 / chapterCount }
        return lastPlace * 100 / TextProgress.maximum
    }

    var progressText: String {
        if isFinished { return "Finished" }
        return type == .book ? "\(percent)% read" : "\(unreadCount) unread"
    }

    static let statuses = [
        "", "Ongoing", "Completed", "Licensed", "Publishing finished", "Cancelled", "On hiatus", "Dropped", "Upcoming",
    ]
}

struct Chapter: Identifiable, Equatable, Hashable {
    var id: Int64 = 0
    var itemId: Int64 = 0
    var url: String
    var name: String
    var scanlator: String?
    var number: Double?
    var uploadedAt: Date?
    /// 0 is the newest.
    var order = 0
    var link: String?
    var isRead = false
    var isBookmarked = false
    /// A page of a manga, or how much of a novel or book was read out of `TextProgress.maximum`.
    var lastPlace = 0
    var fetchedAt = Date(milliseconds: 0)
    var isDownloaded = false
}

struct Category: Identifiable, Equatable, Hashable {
    let id: Int64
    var name: String
}

struct HistoryEntry: Identifiable, Equatable {
    let item: LibraryItem
    let chapter: Chapter
    let readAt: Date
    var id: Int64 { chapter.id }
}

struct ChapterUpdate: Identifiable, Equatable {
    let item: LibraryItem
    let chapter: Chapter
    var id: Int64 { chapter.id }
}

struct Highlight: Identifiable, Equatable {
    enum Tint: Int, CaseIterable {
        case amber, leaf, rose, sky

        var name: String { ["Amber", "Green", "Rose", "Blue"][rawValue] }

        var css: String { ["#f0be6d80", "#7fc79280", "#ec9bb080", "#7db4e880"][rawValue] }

        var color: Color { Color(UIColor(rgb: [0xF0BE6D, 0x7FC792, 0xEC9BB0, 0x7DB4E8][rawValue])) }
    }

    var id: Int64 = 0
    var itemId: Int64
    var chapterId: Int64
    /// Where the text is. It has no place when it was typed in by hand.
    var section: Int?
    var start: Int?
    var end: Int?
    var progress = 0
    var quote: String
    var note = ""
    var tint = Tint.amber
    /// The name of the chapter.
    var place = ""
    var createdAt = Date()
}
