import Foundation

/// Backups in the format of Mihon and Atreides on Android (`.tachibk`), with the same field numbers. Android leaves out
/// values that are their default, so a number that is missing is 0.
struct Backup {
    struct Summary: Equatable {
        var titles = 0
        var manga = 0
        /// Names of sources by id, for titles whose source this app doesn't have.
        var sources: [Int64: String] = [:]
    }

    let database: LibraryDatabase

    // MARK: Restoring

    /// Adds what is in the backup to the library. What was read here stays read.
    func restore(_ data: Data) throws -> Summary {
        let isPacked = data.starts(with: [0x1F, 0x8B])
        let backup = try ProtoMessage(isPacked ? Gzip.unpack(data) : data)
        let titles = try backup.messages(1)
        let categories = try backup.messages(2)
        guard !titles.isEmpty || !categories.isEmpty else { throw BackupProblem.damaged }
        return try database.database.transaction {
            var byOrder: [Int64: Int64] = [:]
            for category in categories.sorted(by: { ($0.long(2) ?? 0) < ($1.long(2) ?? 0) }) {
                if let name = category.text(1), !name.isBlank { byOrder[category.long(2) ?? 0] = try database.addCategory(name) }
            }
            let chosen = try database.categoriesByItem()
            var summary = Summary()
            for title in titles {
                guard let item = try restore(title) else { continue }
                let added = Set(try title.longs(17).compactMap { byOrder[$0] })
                if !added.isEmpty { try database.setCategories(added.union(chosen[item.id] ?? []), of: item.id) }
                summary.titles += 1
                if item.type == .manga, item.sourceId != SourceId.files { summary.manga += 1 }
            }
            for source in try backup.messages(101) { if let id = source.long(2), let name = source.text(1) { summary.sources[id] = name } }
            return summary
        }
    }

    private func restore(_ title: ProtoMessage) throws -> LibraryItem? {
        guard let source = title.long(1), let url = title.text(2) else { return nil }
        var item = try database.keep(LibraryItem(sourceId: source, url: url, title: title.text(3) ?? url))
        item.artist = item.artist ?? title.text(4)
        item.author = item.author ?? title.text(5)
        item.summary = item.summary ?? title.text(6)
        if item.genres.isEmpty { item.genres = title.texts(7) }
        if item.status == 0 { item.status = title.int(8) ?? 0 }
        item.cover = item.cover ?? title.text(9).flatMap { $0.hasPrefix("http") ? $0 : nil }
        if item.addedAt == nil, title.bool(100) ?? true {
            item.addedAt = title.date(13) ?? title.long(107).map { Date(timeIntervalSince1970: Double($0)) } ?? Date()
        }
        if item.chapterFlags == 0 { item.chapterFlags = title.int(101) ?? 0 }
        if item.readerFlags == 0 { item.readerFlags = title.int(103) ?? title.int(14) ?? 0 }
        if item.notes.isEmpty { item.notes = title.text(110) ?? "" }
        if let type = title.int(900).flatMap(ContentType.init) { item.type = type }
        item.pageCount = item.pageCount ?? title.int(903)
        item.halfStars = item.halfStars ?? title.int(904)
        item.isInitialized = item.isInitialized || title.bool(111) ?? false
        try database.update(item)

        var ids = Dictionary(try database.chapters(of: item.id).map { ($0.url, $0) }, uniquingKeysWith: { first, _ in first })
        for saved in try title.messages(16) {
            guard let url = saved.text(1) else { continue }
            let (isRead, isBookmarked, place) = (saved.bool(4) ?? false, saved.bool(5) ?? false, max(saved.int(6) ?? 0, 0))
            if let known = ids[url] {
                if !known.isRead { try database.setPlace(max(place, known.lastPlace), isRead: isRead, of: known.id) }
                if isBookmarked { try database.setBookmarked(true, of: known.id) }
            } else {
                let number = saved.text(15).flatMap(Double.init) ?? saved.float(9) ?? 0
                var chapter = Chapter(
                    itemId: item.id, url: url, name: saved.text(2) ?? url, scanlator: saved.text(3) ?? saved.texts(16).first,
                    // Written with less precision than it is kept in
                    number: number < 0 ? nil : (number * 1000).rounded() / 1000, uploadedAt: saved.date(8),
                    order: saved.int(10) ?? 0, isRead: isRead, isBookmarked: isBookmarked, lastPlace: place,
                    fetchedAt: saved.date(7) ?? Date(milliseconds: 0)
                )
                chapter.id = try database.insert(chapter)
                ids[url] = chapter
            }
        }

        for entry in try title.messages(104) {
            guard let chapter = entry.text(1).flatMap({ ids[$0] }), let readAt = entry.date(2) else { continue }
            try database.restoreHistory(of: chapter, readAt: readAt, milliseconds: entry.long(3) ?? 0)
        }
        let sessions = Set(try database.sessionTimes(of: item.id))
        for session in try title.messages(902) {
            guard let readAt = session.date(1), !sessions.contains(readAt.milliseconds) else { continue }
            try database.addSession(ReadingSession(itemId: item.id, readAt: readAt, seconds: Int((session.long(2) ?? 0) / 1000)))
        }
        let highlights = Set(try database.highlights().filter { $0.itemId == item.id }.map { "\($0.quote)\($0.createdAt.milliseconds)" })
        for saved in try title.messages(901) {
            guard let chapter = saved.text(1).flatMap({ ids[$0] }), let quote = saved.text(2), let createdAt = saved.date(5),
                  !highlights.contains("\(quote)\(createdAt.milliseconds)")
            else { continue }
            _ = try database.save(Highlight(
                itemId: item.id, chapterId: chapter.id, section: saved.int(7), start: saved.int(8), end: saved.int(9), progress: saved.int(6) ?? 0,
                quote: quote, note: saved.text(3) ?? "", tint: saved.int(4).flatMap(Highlight.Tint.init) ?? .amber,
                place: item.type == .book ? "" : chapter.name, createdAt: createdAt
            ))
        }
        let tracked = Set(try database.tracks(of: item.id).map(\.track.trackerId))
        for saved in try title.messages(18) {
            guard let tracker = saved.long(1), !tracked.contains(tracker) else { continue }
            let old = saved.long(3) ?? 0
            try database.save(TrackRow(track: Track(
                itemId: item.id, trackerId: tracker, remoteId: old != 0 ? old : saved.long(100) ?? 0, url: saved.text(4) ?? "", libraryId: saved.long(2),
                title: saved.text(5) ?? "", progress: saved.float(6) ?? 0, total: saved.int(7) ?? 0, score: saved.float(8) ?? 0,
                startedAt: saved.date(10), finishedAt: saved.date(11), isPrivate: saved.bool(12) ?? false
            ), status: saved.long(9) ?? 0))
        }
        return item
    }

    // MARK: Creating

    func create(sourceName: (Int64) -> String) throws -> Data {
        var backup = ProtoWriter()
        let categories = try database.categories()
        let positions = Dictionary(uniqueKeysWithValues: categories.enumerated().map { ($1.id, $0) })
        let chosen = try database.categoriesByItem()
        let highlights = Dictionary(grouping: try database.highlights(), by: \.itemId)
        let sessions = Dictionary(grouping: try database.sessions(), by: \.itemId)
        let items = try database.kept()
        for item in items {
            let chapters = try database.chapters(of: item.id)
            let urls = Dictionary(uniqueKeysWithValues: chapters.map { ($0.id, $0.url) })
            let history = try database.historyTimes(of: item.id)
            let tracks = try database.tracks(of: item.id)
            backup.add(1) { title in
                title.add(1, item.sourceId)
                title.add(2, item.url)
                title.add(3, item.title)
                title.add(4, item.artist)
                title.add(5, item.author)
                title.add(6, item.summary)
                item.genres.forEach { title.add(7, $0) }
                title.add(8, item.status)
                title.add(9, item.cover)
                title.add(13, item.addedAt)
                chapters.forEach { chapter in title.add(16) { write(chapter, &$0) } }
                (chosen[item.id] ?? []).compactMap { positions[$0] }.forEach { title.add(17, $0) }
                tracks.forEach { row in title.add(18) { write(row, &$0) } }
                title.add(100, item.addedAt != nil)
                title.add(101, item.chapterFlags)
                title.add(103, item.readerFlags)
                for entry in history {
                    title.add(104) {
                        $0.add(1, urls[entry.chapter])
                        $0.add(2, entry.readAt)
                        $0.add(3, entry.milliseconds)
                    }
                }
                title.add(110, item.notes)
                title.add(111, item.isInitialized)
                title.add(900, item.type.rawValue)
                (highlights[item.id] ?? []).forEach { highlight in title.add(901) { write(highlight, urls[highlight.chapterId], &$0) } }
                for session in sessions[item.id] ?? [] {
                    title.add(902) {
                        $0.add(1, session.readAt)
                        $0.add(2, Int64(session.seconds) * 1000)
                    }
                }
                title.add(903, item.pageCount)
                title.add(904, item.halfStars)
            }
        }
        for (position, category) in categories.enumerated() {
            backup.add(2) {
                $0.add(1, category.name)
                $0.add(2, position)
                $0.add(3, category.id)
            }
        }
        for source in Set(items.map(\.sourceId)) {
            backup.add(101) {
                $0.add(1, sourceName(source))
                $0.add(2, source)
            }
        }
        return try Gzip.pack(backup.data)
    }

    private func write(_ chapter: Chapter, _ to: inout ProtoWriter) {
        to.add(1, chapter.url)
        to.add(2, chapter.name)
        to.add(3, chapter.scanlator)
        to.add(4, chapter.isRead)
        to.add(5, chapter.isBookmarked)
        to.add(6, chapter.lastPlace)
        to.add(7, chapter.fetchedAt)
        to.add(8, chapter.uploadedAt)
        to.add(9, float: chapter.number ?? -1)
        to.add(10, chapter.order)
        to.add(15, chapter.number.map { $0 == $0.rounded() ? String(Int($0)) : String($0) })
    }

    private func write(_ row: TrackRow, _ to: inout ProtoWriter) {
        let track = row.track
        to.add(1, track.trackerId)
        to.add(2, track.libraryId ?? 0)
        to.add(4, track.url)
        to.add(5, track.title)
        to.add(6, float: track.progress)
        to.add(7, track.total)
        to.add(8, float: track.score)
        to.add(9, row.status)
        to.add(10, track.startedAt)
        to.add(11, track.finishedAt)
        to.add(12, track.isPrivate)
        to.add(100, track.remoteId)
    }

    private func write(_ highlight: Highlight, _ url: String?, _ to: inout ProtoWriter) {
        to.add(1, url ?? "")
        to.add(2, highlight.quote)
        to.add(3, highlight.note)
        to.add(4, highlight.tint.rawValue)
        to.add(5, highlight.createdAt)
        to.add(6, highlight.progress)
        to.add(7, highlight.section)
        to.add(8, highlight.start)
        to.add(9, highlight.end)
    }
}

extension LibraryDatabase {
    /// What is in the library or was read.
    func kept() throws -> [LibraryItem] {
        try database.rows("SELECT id FROM manga WHERE favorite_at IS NOT NULL OR id IN (SELECT manga_id FROM history)")
            .compactMap { try item($0.long("id") ?? 0) }
    }

    func historyTimes(of item: Int64) throws -> [(chapter: Int64, readAt: Date, milliseconds: Int64)] {
        try database.rows("SELECT * FROM history WHERE manga_id = ?", item).map {
            ($0.long("chapter_id") ?? 0, $0.date("read_at") ?? Date(), $0.long("read_duration") ?? 0)
        }
    }

    func restoreHistory(of chapter: Chapter, readAt: Date, milliseconds: Int64) throws {
        try database.run("""
        INSERT INTO history(chapter_id, manga_id, read_at, read_duration) VALUES(?, ?, ?, ?)
        ON CONFLICT(chapter_id) DO UPDATE SET read_at = max(read_at, excluded.read_at), read_duration = max(read_duration, excluded.read_duration)
        """, chapter.id, chapter.itemId, readAt, milliseconds)
    }

    func sessionTimes(of item: Int64) throws -> [Int64] {
        try database.rows("SELECT read_at FROM reading_session WHERE manga_id = ?", item).compactMap { $0.long("read_at") }
    }
}
