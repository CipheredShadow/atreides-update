import Foundation

/// What the app asks of the database about titles, chapters and reading.
struct LibraryDatabase: Sendable {
    let database: Database

    init(url: URL?) throws { database = try Database(url: url, migrations: Schema.migrations) }

    private static let itemQuery = """
    SELECT M.*, coalesce(C.total, 0) AS total, coalesce(C.finished, 0) AS finished, H.read_at AS opened_at,
        coalesce((SELECT last_page_read FROM chapter WHERE id = H.chapter_id), C.place, 0) AS place
    FROM manga M
    LEFT JOIN (SELECT manga_id, count(*) AS total, sum(read) AS finished, max(last_page_read) AS place
        FROM chapter GROUP BY manga_id) C ON C.manga_id = M.id
    LEFT JOIN (SELECT manga_id, chapter_id, max(read_at) AS read_at FROM history GROUP BY manga_id) H ON H.manga_id = M.id
    """

    func library() throws -> [LibraryItem] {
        try database.rows(Self.itemQuery + " WHERE M.favorite_at IS NOT NULL").map(Self.item)
    }

    func item(_ id: Int64) throws -> LibraryItem? { try database.rows(Self.itemQuery + " WHERE M.id = ?", id).first.map(Self.item) }

    func item(source: Int64, url: String) throws -> LibraryItem? {
        try database.rows(Self.itemQuery + " WHERE M.source_id = ? AND M.url = ?", source, url).first.map(Self.item)
    }

    /// The same title as it is kept here, added if it is new.
    func keep(_ item: LibraryItem) throws -> LibraryItem {
        if let known = try self.item(source: item.sourceId, url: item.url) { return known }
        var added = item
        added.id = try database.run(
            "INSERT INTO manga(source_id, url, title) VALUES(?, ?, ?)", item.sourceId, item.url, item.title
        )
        try update(added)
        return added
    }

    func update(_ item: LibraryItem) throws {
        try database.run("""
        UPDATE manga SET title = ?, author = ?, artist = ?, description = ?, genres = ?, status = ?, cover = ?, link = ?,
            favorite_at = ?, notes = ?, content_type = ?, chapter_flags = ?, reader_flags = ?, initialized = ?,
            updated_at = ?, page_count = ?, half_stars = ? WHERE id = ?
        """, item.title, item.author, item.artist, item.summary, Self.json(item.genres), item.status, item.cover, item.link,
        item.addedAt, item.notes, item.type.rawValue, item.chapterFlags, item.readerFlags, item.isInitialized,
        item.updatedAt, item.pageCount, item.halfStars, item.id)
    }

    func delete(_ id: Int64) throws { try database.run("DELETE FROM manga WHERE id = ?", id) }

    // MARK: Chapters

    /// The newest first, as sources list them.
    func chapters(of item: Int64) throws -> [Chapter] {
        try database.rows("SELECT * FROM chapter WHERE manga_id = ? ORDER BY source_order, id DESC", item).map(Self.chapter)
    }

    func chapter(_ id: Int64) throws -> Chapter? { try database.rows("SELECT * FROM chapter WHERE id = ?", id).first.map(Self.chapter) }

    /// Makes the chapters of `item` those in `listed`. What was read stays so.
    /// - Returns: those that are new and weren't read.
    @discardableResult
    func sync(_ listed: [Chapter], of item: Int64, now: Date = Date()) throws -> [Chapter] {
        try database.transaction {
            let known = try chapters(of: item)
            let knownByUrl = Dictionary(known.map { ($0.url, $0) }, uniquingKeysWith: { first, _ in first })
            var urls = Set<String>()
            let listed = listed.filter { urls.insert($0.url).inserted }
            let gone = known.filter { !urls.contains($0.url) }
            // A chapter that comes back under another address was still read
            let readNumbers = Set(gone.filter(\.isRead).compactMap(\.number))
            var added: [Chapter] = []
            for (order, chapter) in listed.enumerated() {
                if let old = knownByUrl[chapter.url] {
                    guard old.name != chapter.name || old.order != order || old.number != chapter.number
                        || old.uploadedAt != chapter.uploadedAt || old.link != chapter.link || old.scanlator != chapter.scanlator
                    else { continue }
                    try database.run("""
                    UPDATE chapter SET name = ?, scanlator = ?, number = ?, date_upload = ?, source_order = ?, link = ? WHERE id = ?
                    """, chapter.name, chapter.scanlator, chapter.number, chapter.uploadedAt, order, chapter.link, old.id)
                } else {
                    var new = chapter
                    new.itemId = item
                    new.order = order
                    new.fetchedAt = now
                    if let number = new.number, readNumbers.contains(number) { new.isRead = true }
                    new.id = try insert(new)
                    if !new.isRead { added.append(new) }
                }
            }
            for chapter in gone { try database.run("DELETE FROM chapter WHERE id = ?", chapter.id) }
            return added
        }
    }

    @discardableResult
    func insert(_ chapter: Chapter) throws -> Int64 {
        try database.run("""
        INSERT INTO chapter(manga_id, url, name, scanlator, number, date_upload, source_order, link, read, bookmark,
            last_page_read, date_fetch) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """, chapter.itemId, chapter.url, chapter.name, chapter.scanlator, chapter.number, chapter.uploadedAt, chapter.order,
        chapter.link, chapter.isRead, chapter.isBookmarked, chapter.lastPlace, chapter.fetchedAt)
    }

    func setPlace(_ place: Int, isRead: Bool, of chapter: Int64) throws {
        // Going back in a chapter that was finished doesn't make it unread
        try database.run("UPDATE chapter SET last_page_read = ?, read = max(read, ?) WHERE id = ?", place, isRead, chapter)
    }

    func setRead(_ isRead: Bool, of chapters: [Int64]) throws {
        try database.transaction {
            for id in chapters {
                try database.run(
                    "UPDATE chapter SET read = ?, last_page_read = CASE WHEN ? THEN last_page_read ELSE 0 END WHERE id = ?",
                    isRead, isRead, id
                )
            }
        }
    }

    func setBookmarked(_ isBookmarked: Bool, of chapter: Int64) throws {
        try database.run("UPDATE chapter SET bookmark = ? WHERE id = ?", isBookmarked, chapter)
    }

    func setDownloaded(_ isDownloaded: Bool, of chapter: Int64) throws {
        try database.run("UPDATE chapter SET downloaded = ? WHERE id = ?", isDownloaded, chapter)
    }

    /// New chapters. Files that were added are no news to who added them.
    func updates(limit: Int = 300) throws -> [ChapterUpdate] {
        let rows = try database.rows("""
        SELECT chapter.* FROM chapter JOIN manga ON manga.id = chapter.manga_id
        WHERE favorite_at IS NOT NULL AND date_fetch > favorite_at AND source_id NOT BETWEEN 0 AND \(SourceId.paper)
        ORDER BY date_fetch DESC, source_order LIMIT ?
        """, limit)
        let items = Dictionary(try library().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return rows.map(Self.chapter).compactMap { chapter in items[chapter.itemId].map { ChapterUpdate(item: $0, chapter: chapter) } }
    }

    // MARK: Reading

    func addHistory(_ chapter: Chapter, at date: Date, seconds: Int = 0) throws {
        try database.run("""
        INSERT INTO history(chapter_id, manga_id, read_at, read_duration) VALUES(?, ?, ?, ?)
        ON CONFLICT(chapter_id) DO UPDATE SET read_at = excluded.read_at, read_duration = read_duration + excluded.read_duration
        """, chapter.id, chapter.itemId, date, seconds * 1000)
    }

    func history(limit: Int = 500) throws -> [HistoryEntry] {
        let rows = try database.rows("""
        SELECT chapter.*, history.read_at FROM history JOIN chapter ON chapter.id = history.chapter_id
        ORDER BY read_at DESC LIMIT ?
        """, limit)
        var items: [Int64: LibraryItem] = [:]
        return try rows.compactMap { row in
            let chapter = Self.chapter(row)
            if items[chapter.itemId] == nil { items[chapter.itemId] = try item(chapter.itemId) }
            guard let item = items[chapter.itemId], let readAt = row.date("read_at") else { return nil }
            return HistoryEntry(item: item, chapter: chapter, readAt: readAt)
        }
    }

    func removeHistory(of chapter: Int64?) throws {
        if let chapter { try database.run("DELETE FROM history WHERE chapter_id = ?", chapter) } else { try database.run("DELETE FROM history") }
    }

    func addSession(_ session: ReadingSession) throws {
        try database.run(
            "INSERT INTO reading_session(manga_id, read_at, duration) VALUES(?, ?, ?)",
            session.itemId, session.readAt, session.seconds * 1000
        )
    }

    func sessions() throws -> [ReadingSession] {
        try database.rows("SELECT * FROM reading_session ORDER BY read_at").map {
            ReadingSession(itemId: $0.long("manga_id"), readAt: $0.date("read_at") ?? Date(), seconds: ($0.int("duration") ?? 0) / 1000)
        }
    }

    // MARK: Highlights

    func highlights() throws -> [Highlight] {
        try database.rows("SELECT * FROM highlight ORDER BY created_at").map { row in
            Highlight(
                id: row.long("id") ?? 0, itemId: row.long("manga_id") ?? 0, chapterId: row.long("chapter_id") ?? 0,
                section: row.int("section"), start: row.int("start_offset"), end: row.int("end_offset"),
                progress: row.int("progress") ?? 0, quote: row.text("quote") ?? "", note: row.text("note") ?? "",
                tint: row.int("color").flatMap(Highlight.Tint.init) ?? .amber, place: row.text("place") ?? "",
                createdAt: row.date("created_at") ?? Date()
            )
        }
    }

    func save(_ highlight: Highlight) throws -> Highlight {
        var saved = highlight
        saved.id = try database.run("""
        INSERT OR REPLACE INTO highlight(id, manga_id, chapter_id, section, start_offset, end_offset, progress, quote, note,
            color, place, created_at) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """, highlight.id == 0 ? nil : highlight.id, highlight.itemId, highlight.chapterId, highlight.section, highlight.start,
        highlight.end, highlight.progress, highlight.quote, highlight.note, highlight.tint.rawValue, highlight.place, highlight.createdAt)
        return saved
    }

    func deleteHighlight(_ id: Int64) throws { try database.run("DELETE FROM highlight WHERE id = ?", id) }

    // MARK: Categories

    func categories() throws -> [Category] {
        try database.rows("SELECT * FROM category ORDER BY position, id").map { Category(id: $0.long("id") ?? 0, name: $0.text("name") ?? "") }
    }

    func categoriesByItem() throws -> [Int64: Set<Int64>] {
        try database.rows("SELECT * FROM manga_category").reduce(into: [:]) { result, row in
            guard let item = row.long("manga_id"), let category = row.long("category_id") else { return }
            result[item, default: []].insert(category)
        }
    }

    @discardableResult
    func addCategory(_ name: String) throws -> Int64 {
        if let known = try database.rows("SELECT id FROM category WHERE name = ?", name).first?.long("id") { return known }
        return try database.run("INSERT INTO category(name, position) VALUES(?, (SELECT count(*) FROM category))", name)
    }

    func save(_ categories: [Category]) throws {
        try database.transaction {
            let kept = Set(categories.map(\.id))
            for old in try self.categories() where !kept.contains(old.id) { try database.run("DELETE FROM category WHERE id = ?", old.id) }
            for (position, category) in categories.enumerated() {
                try database.run("UPDATE category SET name = ?, position = ? WHERE id = ?", category.name, position, category.id)
            }
        }
    }

    func setCategories(_ categories: Set<Int64>, of item: Int64) throws {
        try database.transaction {
            try database.run("DELETE FROM manga_category WHERE manga_id = ?", item)
            for category in categories { try database.run("INSERT INTO manga_category(manga_id, category_id) VALUES(?, ?)", item, category) }
        }
    }

    // MARK: Rows

    private static func item(_ row: Row) -> LibraryItem {
        LibraryItem(
            id: row.long("id") ?? 0, sourceId: row.long("source_id") ?? 0, url: row.text("url") ?? "", title: row.text("title") ?? "",
            author: row.text("author"), artist: row.text("artist"), summary: row.text("description"),
            genres: list(row.text("genres")), status: row.int("status") ?? 0, cover: row.text("cover"), link: row.text("link"),
            addedAt: row.date("favorite_at"), notes: row.text("notes") ?? "",
            type: row.int("content_type").flatMap(ContentType.init) ?? .manga, chapterFlags: row.int("chapter_flags") ?? 0,
            readerFlags: row.int("reader_flags") ?? 0, isInitialized: row.bool("initialized"), updatedAt: row.date("updated_at"),
            pageCount: row.int("page_count"), halfStars: row.int("half_stars"), chapterCount: row.int("total") ?? 0,
            readCount: row.int("finished") ?? 0, lastPlace: row.int("place") ?? 0, openedAt: row.date("opened_at")
        )
    }

    private static func chapter(_ row: Row) -> Chapter {
        Chapter(
            id: row.long("id") ?? 0, itemId: row.long("manga_id") ?? 0, url: row.text("url") ?? "", name: row.text("name") ?? "",
            scanlator: row.text("scanlator"), number: row.double("number"), uploadedAt: row.date("date_upload"),
            order: row.int("source_order") ?? 0, link: row.text("link"), isRead: row.bool("read"), isBookmarked: row.bool("bookmark"),
            lastPlace: row.int("last_page_read") ?? 0, fetchedAt: row.date("date_fetch") ?? Date(milliseconds: 0),
            isDownloaded: row.bool("downloaded")
        )
    }

    private static func json(_ list: [String]) -> String {
        (try? JSONEncoder().encode(list)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }

    private static func list(_ json: String?) -> [String] {
        json.flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? []
    }
}

struct ReadingSession: Equatable {
    var itemId: Int64?
    var readAt: Date
    var seconds: Int
}
