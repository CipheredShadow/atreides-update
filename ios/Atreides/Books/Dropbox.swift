import Foundation
import Network
import SwiftUI

/// The parts of the Dropbox API the app uses. It only ever reads.
struct DropboxApi: Sendable {
    static let key = "cmvhfzpj4bj8488"

    struct Entry: Decodable, Sendable, Equatable {
        var tag: String
        var name: String
        var id: String?
        var path: String?
        var rev: String?
        var size: Int64?

        enum CodingKeys: String, CodingKey {
            case tag = ".tag", name, id, path = "path_lower", rev, size
        }
    }

    struct Listing: Decodable, Sendable {
        let entries: [Entry]
        let cursor: String
        let has_more: Bool
    }

    struct Problem: LocalizedError {
        let status: Int
        let text: String
        var errorDescription: String? { "Dropbox: \(text.prefix(200)) (\(status))" }
    }

    private struct Account: Decodable {
        struct Name: Decodable { let display_name: String }
        let name: Name
    }

    let session: OAuthSession

    init(secrets: Secrets = Keychain.shared, session: URLSession = URLSession(configuration: .ephemeral)) {
        self.session = OAuthSession(.init(
            service: "Dropbox", clientId: Self.key, redirect: "db-\(Self.key)://2/token",
            authorize: "https://www.dropbox.com/oauth2/authorize", token: "https://api.dropboxapi.com/oauth2/token",
            scope: "account_info.read files.metadata.read files.content.read", extra: ["token_access_type": "offline"]
        ), secrets: secrets, session: session)
    }

    private func call<T: Decodable>(_ endpoint: String, _ arguments: [String: Any]?) async throws -> T {
        var request = URLRequest(url: URL(string: "https://api.dropboxapi.com/2/\(endpoint)")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try arguments.map { try JSONSerialization.data(withJSONObject: $0) } ?? Data("null".utf8)
        let (data, response) = try await session.data(for: request)
        guard response.statusCode == 200 else { throw Problem(status: response.statusCode, text: String(decoding: data, as: UTF8.self)) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    func accountName() async throws -> String { (try await call("users/get_current_account", nil) as Account).name.display_name }
    func list(_ folder: String) async throws -> Listing { try await call("files/list_folder", ["path": folder, "recursive": true, "limit": 2000]) }
    func list(after cursor: String) async throws -> Listing { try await call("files/list_folder/continue", ["cursor": cursor]) }

    func download(_ id: String, to target: URL) async throws {
        var request = URLRequest(url: URL(string: "https://content.dropboxapi.com/2/files/download")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("{\"path\":\"\(id)\"}", forHTTPHeaderField: "Dropbox-API-Arg")
        let (file, response) = try await session.download(for: request)
        guard response.statusCode == 200 else {
            throw Problem(status: response.statusCode, text: (try? String(contentsOf: file, encoding: .utf8)) ?? "")
        }
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: file, to: target)
    }
}

/// The books in a Dropbox folder, by where they are.
struct DropboxFiles {
    private(set) var files: [String: DropboxApi.Entry] = [:]

    mutating func apply(_ changes: [DropboxApi.Entry]) {
        for entry in changes {
            guard let path = entry.path else { continue }
            // Whatever was there is gone, with everything in it if it was a folder
            if entry.tag == "folder" { files[path] = nil } else { files = files.filter { $0.key != path && !$0.key.hasPrefix(path + "/") } }
            if entry.tag == "file", BookFile.types.contains((entry.name as NSString).pathExtension.lowercased()) { files[path] = entry }
        }
    }
}

/// Books in the user's Dropbox. Unless all are to be kept, only the last one that was opened stays on the device.
@MainActor
final class DropboxStore: ObservableObject {
    struct Book: Identifiable, Equatable {
        let id: String
        let name: String
        let rev: String
        let size: Int64

        /// Stays the same when the file is moved or renamed, and is the same on Android.
        var url: String { "\(id).\((name as NSString).pathExtension.lowercased())" }
        var title: String { (name as NSString).deletingPathExtension }
    }

    @AppStorage("dropbox_account") private(set) var account = ""
    @AppStorage("dropbox_folder") var folder = ""
    @AppStorage("dropbox_keep_books") var keepsBooks = false
    @AppStorage("dropbox_mobile_data") var usesMobileData = false
    @Published private(set) var books: [Book] = []
    @Published private(set) var progress: (done: Int, total: Int)?
    @Published private(set) var problem: String?
    @Published private(set) var unreadable: [String: String] = [:]

    private let library: LibraryStore
    private let api: DropboxApi
    private let page = LoginPage()
    private let network = NWPathMonitor()
    private var work: Task<Void, Never>?

    private var kept: URL { library.folder.appendingPathComponent("Dropbox") }
    private var temporary: URL { .cachesDirectory.appendingPathComponent("dropbox") }
    private var place: URL { keepsBooks ? kept : temporary }

    var isLoggedIn: Bool { !account.isEmpty }

    init(library: LibraryStore, api: DropboxApi = DropboxApi()) {
        self.library = library
        self.api = api
        for folder in [kept, temporary] { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        network.start(queue: .global())
    }

    func login() async {
        do {
            let attempt = api.session.start()
            guard let answer = try await page.open(attempt.url, scheme: "db-\(DropboxApi.key)") else { return }
            try await api.session.finish(attempt, answer)
            account = try await api.accountName()
            sync()
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Also deletes the books on the device, which belong to the account.
    func logout() async {
        work?.cancel()
        await api.session.clear()
        account = ""
        books = []
        progress = nil
        problem = nil
        clear(kept)
        clear(temporary)
    }

    private func clear(_ folder: URL, except name: String? = nil) {
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where file.lastPathComponent != name {
            try? FileManager.default.removeItem(at: file)
        }
    }

    var keptSize: Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: kept, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    /// Lists the books, and looks into those that are new for their title and cover.
    func sync() {
        guard isLoggedIn else { return }
        work?.cancel()
        work = Task { await run() }
    }

    private func run() async {
        problem = nil
        do {
            let path = folder.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            var files = DropboxFiles()
            var listing = try await api.list(path.isEmpty ? "" : "/\(path)")
            files.apply(listing.entries)
            while listing.has_more {
                listing = try await api.list(after: listing.cursor)
                files.apply(listing.entries)
            }
            try Task.checkCancellation()
            books = files.files.values.compactMap { entry in entry.id.map { Book(id: $0, name: entry.name, rev: entry.rev ?? "", size: entry.size ?? 0) } }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            if !keepsBooks { clear(kept) }
            try await lookInto(books.filter { item(of: $0)?.isInitialized != true || (keepsBooks && !FileManager.default.fileExists(atPath: file(of: $0).path)) })
        } catch let error as DropboxApi.Problem where error.status == 409 {
            problem = "Dropbox has no folder “\(folder)”."
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
        if !Task.isCancelled { progress = nil }
    }

    private func lookInto(_ missing: [Book]) async throws {
        for (index, book) in missing.enumerated() {
            progress = (index, missing.count)
            if network.currentPath.isExpensive, !usesMobileData {
                problem = "\(missing.count - index) books wait for Wi-Fi."
                return
            }
            do {
                _ = try await fetch(book)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                unreadable[book.id] = error.localizedDescription
            }
        }
    }

    private func file(of book: Book) -> URL { place.appendingPathComponent(name(book.url, book.rev)) }
    private func name(_ url: String, _ rev: String) -> String { "\(url.replacingOccurrences(of: ":", with: "_")).\(rev).\((url as NSString).pathExtension)" }

    func item(of book: Book) -> LibraryItem? { try? library.database.item(source: SourceId.dropbox, url: book.url) }

    /// The book as a title, looked into for what it says about itself if that wasn't done yet.
    @discardableResult
    func fetch(_ book: Book) async throws -> LibraryItem {
        let known = item(of: book)
        if let known, known.isInitialized, !keepsBooks { return known }
        let isKept = keepsBooks
        let target = isKept ? file(of: book) : temporary.appendingPathComponent("look-\(UUID().uuidString).\((book.url as NSString).pathExtension)")
        defer { if !isKept { try? FileManager.default.removeItem(at: target) } }
        if !FileManager.default.fileExists(atPath: target.path) { try await api.download(book.id, to: target) }
        if let known, known.isInitialized { return known }
        let title = book.title
        let about = try await Task.detached { try BookFile.read(target, name: title) }.value
        var item = LibraryItem(sourceId: SourceId.dropbox, url: book.url, title: book.title)
        item.type = .book
        return try library.keep(item, as: about)
    }

    /// The file of a title, from the device if it is there.
    func open(_ item: LibraryItem) async throws -> URL {
        let prefix = item.url.replacingOccurrences(of: ":", with: "_") + "."
        let saved = [kept, temporary].flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
            .filter { $0.lastPathComponent.hasPrefix(prefix) }
        let listed = books.first { $0.url == item.url }
        if let current = saved.first(where: { file in listed.map { file.lastPathComponent == name($0.url, $0.rev) } ?? true }) { return current }
        let target = place.appendingPathComponent(name(item.url, listed?.rev ?? "0"))
        do {
            try await api.download((item.url as NSString).deletingPathExtension, to: target)
        } catch {
            // An older version is better than nothing without a connection
            if let older = saved.first { return older }
            throw error
        }
        if !keepsBooks { clear(temporary, except: target.lastPathComponent) }
        return target
    }
}
