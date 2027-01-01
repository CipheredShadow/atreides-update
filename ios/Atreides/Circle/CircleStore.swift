import SwiftUI

/// The Circle on this phone: the user's own page, and those friends sent.
@MainActor
final class CircleStore: ObservableObject {
    enum Found: Equatable { case newMember, newer, nothingNew, mine, notJoined }

    @Published private(set) var circle: Circle?
    /// A page of someone who isn't in the Circle yet, until the user lets them in or not.
    @Published var asking: CirclePage?
    @Published var message: String?

    private let library: LibraryStore
    private let folder: URL

    init(library: LibraryStore) {
        self.library = library
        folder = library.folder.appendingPathComponent("Circle")
        try? FileManager.default.createDirectory(at: folder.appendingPathComponent("friends"), withIntermediateDirectories: true)
        guard let mine = read(mineFile) else { return }
        let files = (try? FileManager.default.contentsOfDirectory(at: folder.appendingPathComponent("friends"), includingPropertiesForKeys: nil)) ?? []
        circle = Circle(mine: mine, friends: files.compactMap(read).sorted { $0.member.name < $1.member.name })
    }

    private var mineFile: URL { folder.appendingPathComponent("mine.json") }
    private func file(of member: String) -> URL { folder.appendingPathComponent("friends/\(member).json") }

    private func read(_ file: URL) -> CirclePage? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        do { return try CirclePage.read(data) } catch {
            message = "A page of the Circle can't be read."
            return nil
        }
    }

    // MARK: My page

    func join(_ name: String) {
        // A page that can't be read is not written over
        guard circle == nil, !FileManager.default.fileExists(atPath: mineFile.path) else { return }
        save(CirclePage(member: .init(id: UUID().uuidString.lowercased(), name: name.trimmingCharacters(in: .whitespaces)), updatedAt: Date()))
    }

    private func save(_ page: CirclePage) {
        do {
            try page.data().write(to: mineFile, options: .atomic)
            circle = Circle(mine: page, friends: circle?.friends ?? [])
        } catch {
            message = error.localizedDescription
        }
    }

    func edit(_ change: (inout CirclePage) -> Void) {
        guard var page = circle?.mine else { return }
        change(&page)
        guard page != circle?.mine else { return }
        page.updatedAt = Date()
        save(page)
    }

    func rename(_ name: String) { edit { $0.member.name = name.trimmingCharacters(in: .whitespaces) } }

    /// Takes the place of what the user said about the same title before.
    func share(_ share: CirclePage.Share) { edit { $0.shares = ($0.shares ?? []).filter { $0.title.key != share.title.key } + [share] } }
    func unshare(_ key: String) { edit { $0.shares?.removeAll { $0.title.key == key } } }

    /// - Parameter status: nil to take the title off the user's own list.
    func setReading(_ title: CirclePage.Title, _ status: CirclePage.Status?) {
        let progress = progress(of: title)
        edit { page in
            page.readings = (page.readings ?? []).filter { $0.title.key != title.key } + (status.map {
                [.init(title: title, status: $0, chapter: progress.lastReadChapter, percent: progress.percent, updatedAt: Date())]
            } ?? [])
        }
    }

    func comment(_ comment: CirclePage.Comment) { edit { $0.comments = ($0.comments ?? []) + [comment] } }
    func deleteComment(_ id: String) { edit { $0.comments?.removeAll { $0.id == id } } }
    func setResolved(_ id: String, _ isResolved: Bool) {
        edit { page in
            var resolved = page.resolved ?? []
            if isResolved { resolved.insert(id) } else { resolved.remove(id) }
            page.resolved = resolved
        }
    }

    // MARK: My copies

    /// The user's own copy of a title, wherever they read it from.
    func copy(of title: CirclePage.Title) -> LibraryItem? {
        let same = library.items.filter { CirclePage.Title($0).key == title.key }
        return same.first { $0.sourceId == title.sourceId } ?? same.first ?? (try? library.database.item(source: title.sourceId, url: title.url))
    }

    func progress(of title: CirclePage.Title) -> CircleProgress {
        CircleProgress(type: title.type, chapters: copy(of: title).map(library.chapters) ?? [])
    }

    /// Tells how far the user got in the titles they gave a status.
    func catchUp() {
        guard let readings = circle?.mine.readings, !library.isIncognito else { return }
        let updated = readings.map { reading -> CirclePage.Reading in
            let progress = progress(of: reading.title)
            var current = reading
            if progress.isStarted, [.interested, .planned].contains(reading.status) { current.status = .reading }
            current.chapter = progress.lastReadChapter ?? reading.chapter
            current.percent = progress.percent ?? reading.percent
            if current != reading { current.updatedAt = Date() }
            return current
        }
        edit { $0.readings = updated }
    }

    // MARK: Friends

    /// The user's page as a file to send.
    func fileToSend() -> URL? {
        catchUp()
        guard let mine = circle?.mine else { return nil }
        let name = mine.member.name.filter { $0.isLetter || $0.isNumber || $0 == " " }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Circle \(name).json")
        do {
            try mine.data().write(to: file, options: .atomic)
            return file
        } catch {
            message = error.localizedDescription
            return nil
        }
    }

    func check(_ page: CirclePage) -> Found {
        guard let circle else { return .notJoined }
        if page.member.id == circle.mine.member.id { return .mine }
        guard let known = circle.friends.first(where: { $0.member.id == page.member.id }) else { return .newMember }
        return page.updatedAt > known.updatedAt ? .newer : .nothingNew
    }

    func add(_ file: URL) {
        let isScoped = file.startAccessingSecurityScopedResource()
        defer { if isScoped { file.stopAccessingSecurityScopedResource() } }
        do {
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= CirclePage.maxBytes else { throw CirclePage.Unreadable() }
            let page = try CirclePage.read(Data(contentsOf: file))
            switch check(page) {
            case .newMember: asking = page
            case .newer:
                accept(page)
                message = "Added the latest from \(page.member.name)."
            case .nothingNew: message = "Nothing new from \(page.member.name)."
            case .mine: message = "That is your own Circle file. Send it to a friend instead."
            case .notJoined: message = "Open Library > Circle and enter your name first."
            }
        } catch {
            message = error.localizedDescription
        }
    }

    /// Checked again, since the page may have been replaced since the user was asked about it.
    func accept(_ page: CirclePage) {
        guard let circle, [.newMember, .newer].contains(check(page)) else { return }
        do {
            try page.data().write(to: file(of: page.member.id), options: .atomic)
            self.circle = Circle(mine: circle.mine, friends: (circle.friends.filter { $0.member.id != page.member.id } + [page]).sorted { $0.member.name < $1.member.name })
        } catch {
            message = error.localizedDescription
        }
    }

    func remove(_ member: String) {
        guard let circle else { return }
        try? FileManager.default.removeItem(at: file(of: member))
        self.circle = Circle(mine: circle.mine, friends: circle.friends.filter { $0.member.id != member })
    }
}
