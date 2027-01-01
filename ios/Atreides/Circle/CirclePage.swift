import Foundation

/// Everything one member shares, in the same form as on Android so that the files fit both. Only its member writes it,
/// so a newer page always replaces an older one whole.
struct CirclePage: Codable, Equatable {
    struct Member: Codable, Equatable, Hashable, Identifiable {
        var id: String
        var name: String
    }

    /// A title as every member knows it, whatever source each of them reads it from.
    struct Title: Codable, Equatable {
        var type: ContentType
        var title: String
        var author: String?
        var cover: String?
        var sourceId: Int64
        var url: String

        private enum Key: String, CodingKey { case type, title, author, cover, sourceId, url }

        var key: String {
            let letters = title.lowercased().filter { $0.isLetter || $0.isNumber }
            return "\(type.single):\(letters.isEmpty ? title.trimmingCharacters(in: .whitespacesAndNewlines) : letters)"
        }

        init(type: ContentType, title: String, author: String? = nil, cover: String? = nil, sourceId: Int64, url: String) {
            (self.type, self.title, self.author, self.cover, self.sourceId, self.url) = (type, title, author, cover, sourceId, url)
        }

        init(_ item: LibraryItem) {
            self.init(
                type: item.type, title: item.title, author: item.author.flatMap { $0.isBlank ? nil : $0 },
                // A cover kept on this device can't be seen from another
                cover: item.cover.flatMap { $0.hasPrefix("http") ? $0 : nil }, sourceId: item.sourceId, url: item.url
            )
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: Key.self)
            let name = try values.decode(String.self, forKey: .type)
            guard let type = ContentType.allCases.first(where: { $0.single == name }) else {
                throw DecodingError.dataCorruptedError(forKey: .type, in: values, debugDescription: name)
            }
            self.init(
                type: type, title: try values.decode(String.self, forKey: .title), author: try values.decodeIfPresent(String.self, forKey: .author),
                cover: try values.decodeIfPresent(String.self, forKey: .cover), sourceId: try values.decode(Int64.self, forKey: .sourceId),
                url: try values.decode(String.self, forKey: .url)
            )
        }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: Key.self)
            try values.encode(type.single, forKey: .type)
            try values.encode(title, forKey: .title)
            try values.encodeIfPresent(author, forKey: .author)
            try values.encodeIfPresent(cover, forKey: .cover)
            try values.encode(sourceId, forKey: .sourceId)
            try values.encode(url, forKey: .url)
        }
    }

    struct Share: Codable, Equatable {
        var title: Title
        var note: String
        var rating: Int?
        /// Ids of the members it is meant for, or none when it is for everyone.
        var recipients: Set<String>?
        var sharedAt: Date
    }

    enum Status: String, Codable, CaseIterable {
        case interested = "Interested", planned = "Planned", reading = "Reading", completed = "Completed", dropped = "Dropped"
        var name: String { self == .planned ? "Plan to read" : rawValue }
    }

    struct Reading: Codable, Equatable {
        var title: Title
        var status: Status
        var chapter: Double?
        /// How much of a book was read, whose chapters aren't counted.
        var percent: Int?
        var updatedAt: Date

        var text: String {
            guard status == .reading else { return status.name }
            if let chapter { return "Chapter \(chapter.formatted())" }
            return percent.flatMap { $0 > 0 ? "\($0)% read" : nil } ?? status.name
        }
    }

    struct Anchor: Codable, Equatable {
        struct TextSpot: Codable, Equatable {
            var section: Int
            var start: Int
            var end: Int
            var quote: String
        }

        /// A point as a fraction of the page's picture, or the page as a whole without one.
        struct PageSpot: Codable, Equatable {
            var index: Int
            var x: Double?
            var y: Double?
        }

        var chapterName: String
        /// Below 0 when the chapter has none.
        var chapterNumber: Double
        /// How far into the chapter it is, counted as the reading progress of the chapter is.
        var progress: Int
        var text: TextSpot?
        var page: PageSpot?

        var isWholeChapter: Bool { text == nil && page == nil }

        var place: String {
            let chapter = chapterNumber >= 0 ? "Chapter \(chapterNumber.formatted())" : chapterName
            return page.map { "\(chapter) · Page \($0.index + 1)" } ?? chapter
        }
    }

    struct Comment: Codable, Equatable, Identifiable {
        var id = UUID().uuidString.lowercased()
        var title: Title
        var text: String
        var parentId: String?
        /// The place it is about, or nil when it is about the whole title.
        var anchor: Anchor?
        var opensAfterChapter: Double?
        var opensOn: Date?
        var writtenAt = Date()
    }

    var member: Member
    var updatedAt: Date
    var shares: [Share]?
    var readings: [Reading]?
    var comments: [Comment]?
    /// Ids of the comments, by anyone, this member marked as settled.
    var resolved: Set<String>?

    struct Unreadable: LocalizedError {
        var errorDescription: String? { "That isn't a Circle file." }
    }

    /// Far more than years of comments take, so a file picked by mistake isn't read whole.
    static let maxBytes = 10 * 1024 * 1024

    static func read(_ data: Data) throws -> CirclePage {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            guard let date = date(text) else { throw Unreadable() }
            return date
        }
        guard data.count <= maxBytes, let page = try? decoder.decode(CirclePage.self, from: data), !page.member.name.isBlank,
              UUID(uuidString: page.member.id)?.uuidString.lowercased() == page.member.id
        else { throw Unreadable() }
        return page
    }

    /// Android writes up to nine digits of a second, which the system's own reader doesn't take.
    static func date(_ text: String) -> Date? {
        let parts = text.dropLast(text.hasSuffix("Z") ? 1 : 0).split(separator: ".")
        guard text.hasSuffix("Z"), let whole = parts.first, let date = ISO8601DateFormatter().date(from: whole + "Z") else { return nil }
        return date.addingTimeInterval(parts.count > 1 ? Double("0.\(parts[1])") ?? 0 : 0)
    }

    func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions.insert(.withFractionalSeconds)
            var container = encoder.singleValueContainer()
            try container.encode(formatter.string(from: date))
        }
        return try encoder.encode(self)
    }
}

/// How far the user has read their own copy of a title, which can come from another source than a friend's.
struct CircleProgress {
    var type = ContentType.manga
    var chapters: [Chapter] = []

    var lastReadChapter: Double? { type == .book ? nil : chapters.filter(\.isRead).compactMap(\.number).filter { $0 >= 0 }.max() }

    /// Only for a book in one file, as what the files of others hold can't be compared.
    var percent: Int? {
        guard type == .book, chapters.count == 1 else { return nil }
        return chapters[0].isRead ? 100 : chapters[0].lastPlace * 100 / TextProgress.maximum
    }

    var isStarted: Bool { chapters.contains { $0.isRead || $0.lastPlace > 0 } }

    /// Sources name the same chapter differently, so its name only counts when it has no number.
    func chapters(at anchor: CirclePage.Anchor) -> [Chapter] {
        // The one file of a book is named differently on every device
        if type == .book, chapters.count == 1 { return chapters }
        return chapters.filter { anchor.chapterNumber >= 0 ? $0.number == anchor.chapterNumber : $0.name == anchor.chapterName }
    }

    func hasReached(_ anchor: CirclePage.Anchor) -> Bool {
        // What is said about a whole chapter can give away its end, while a book in one file has no end to wait for
        let waitsForEnd = anchor.isWholeChapter && type != .book
        // A chapter that was never opened is also at its first page
        if chapters(at: anchor).contains(where: { $0.isRead || (!waitsForEnd && $0.lastPlace >= max(anchor.progress, 1)) }) { return true }
        return anchor.chapterNumber >= 0 && chapters.contains { ($0.number ?? -1) > anchor.chapterNumber && ($0.isRead || $0.lastPlace > 0) }
    }
}

/// What all members share, put together.
struct Circle: Equatable {
    struct Authored<Value: Equatable>: Equatable {
        let member: CirclePage.Member
        let value: Value
    }

    struct Entry: Identifiable, Equatable {
        let title: CirclePage.Title
        let shares: [Authored<CirclePage.Share>]
        let readings: [Authored<CirclePage.Reading>]
        var id: String { title.key }
        func isFor(_ member: String) -> Bool { shares.contains { $0.value.recipients?.contains(member) == true } }
    }

    struct Thread: Identifiable, Equatable {
        let comment: Authored<CirclePage.Comment>
        let replies: [Authored<CirclePage.Comment>]
        let isMine: Bool
        let isResolved: Bool
        var id: String { comment.value.id }
        var anchor: CirclePage.Anchor? { comment.value.anchor }
    }

    /// Why a conversation is still closed to the reader.
    enum Lock: Equatable {
        case untilDate(Date), afterChapter(Double), atPlace

        var text: String {
            switch self {
            case let .untilDate(date): "Opens: \(date.formatted(date: .abbreviated, time: .omitted))"
            case let .afterChapter(chapter): "Opens once you have read chapter \(chapter.formatted())"
            case .atPlace: "You haven't read this far yet"
            }
        }
    }

    let mine: CirclePage
    let friends: [CirclePage]

    var pages: [CirclePage] { [mine] + friends }

    /// Everything that was recommended. What was shared last comes first.
    var shelf: [Entry] {
        var seen = Set<String>()
        return pages.flatMap { $0.shares ?? [] }.sorted { $0.sharedAt > $1.sharedAt }
            .filter { seen.insert($0.title.key).inserted }
            .map { entry(of: $0.title) }
    }

    /// What is being read, by most members first.
    var together: [Entry] {
        let titles = pages.flatMap { $0.readings ?? [] }.filter { $0.status == .reading }.map(\.title)
        let counts = Dictionary(titles.map { ($0.key, 1) }, uniquingKeysWith: +)
        var seen = Set<String>()
        return titles.filter { seen.insert($0.key).inserted }.sorted { counts[$0.key]! > counts[$1.key]! }.map(entry(of:))
    }

    /// Every conversation, the newest first.
    var threads: [Thread] {
        let comments = pages.flatMap { page in (page.comments ?? []).map { Authored(member: page.member, value: $0) } }
        let replies = Dictionary(grouping: comments.filter { $0.value.parentId != nil }) { $0.value.parentId! }
        let resolved = pages.reduce(into: Set<String>()) { $0.formUnion($1.resolved ?? []) }
        return comments.filter { $0.value.parentId == nil }.map { comment in
            Thread(
                comment: comment, replies: (replies[comment.value.id] ?? []).sorted { $0.value.writtenAt < $1.value.writtenAt },
                isMine: comment.member.id == mine.member.id, isResolved: resolved.contains(comment.value.id)
            )
        }.sorted { $0.comment.value.writtenAt > $1.comment.value.writtenAt }
    }

    func threads(of key: String) -> [Thread] { threads.filter { $0.comment.value.title.key == key } }

    func entry(_ key: String) -> Entry? {
        for page in pages {
            var titles: [CirclePage.Title] = (page.shares ?? []).map(\.title)
            titles += (page.readings ?? []).map(\.title)
            titles += (page.comments ?? []).map(\.title)
            if let title = titles.first(where: { $0.key == key }) { return entry(of: title) }
        }
        return nil
    }

    private func entry(of title: CirclePage.Title) -> Entry {
        let key = title.key
        var shares: [Authored<CirclePage.Share>] = []
        var readings: [Authored<CirclePage.Reading>] = []
        for page in pages {
            if let share = page.shares?.first(where: { $0.title.key == key }) { shares.append(Authored(member: page.member, value: share)) }
            if let reading = page.readings?.first(where: { $0.title.key == key }) { readings.append(Authored(member: page.member, value: reading)) }
        }
        return Entry(title: title, shares: shares.sorted { $0.value.sharedAt < $1.value.sharedAt }, readings: readings)
    }
}

extension Circle.Thread {
    /// - Parameter isAtPlace: whether the place it is about is on screen, which makes having read up to it beside the point.
    func lock(for progress: CircleProgress, now: Date = Date(), isAtPlace: Bool = false) -> Circle.Lock? {
        if isMine { return nil }
        if let opensOn = comment.value.opensOn, now < opensOn { return .untilDate(opensOn) }
        if let chapter = comment.value.opensAfterChapter, (progress.lastReadChapter ?? -1) < chapter { return .afterChapter(chapter) }
        if let anchor, !isAtPlace || anchor.isWholeChapter, !progress.hasReached(anchor) { return .atPlace }
        return nil
    }
}
