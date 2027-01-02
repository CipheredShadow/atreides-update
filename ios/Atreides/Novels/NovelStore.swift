import Foundation
import SwiftUI

/// The novel plugins: finds, installs and updates them, and asks them for what the app shows.
@MainActor
final class NovelStore: ObservableObject {
    /// The plugins that come with LNReader.
    static let lnreader = "https://raw.githubusercontent.com/LNReader/lnreader-plugins/plugins/v3.0.0/.dist/plugins.min.json"

    struct Problem: LocalizedError {
        let errorDescription: String?
    }

    @Published private(set) var installed: [NovelPlugin] = []
    @Published private(set) var available: [NovelListing] = []
    @Published private(set) var isRefreshing = false
    @Published private(set) var changing = Set<String>()
    @Published var problem: String?

    let library: LibraryStore
    private let folder: URL
    private let caches: URL
    private let configuration: URLSessionConfiguration
    /// The engines used last, with the last one at the end. Each takes some megabytes.
    private var runtimes: [(id: Int64, runtime: PluginRuntime)] = []

    init(library: LibraryStore, configuration: URLSessionConfiguration = Web.configuration) {
        self.library = library
        self.configuration = configuration
        folder = library.folder.appendingPathComponent("Plugins")
        caches = URL.cachesDirectory.appendingPathComponent("chapters")
        for folder in [folder, caches, texts] { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        if let data = try? Data(contentsOf: index) { installed = (try? JSONDecoder().decode([NovelPlugin].self, from: data)) ?? [] }
    }

    private var index: URL { folder.appendingPathComponent("installed.json") }
    private var texts: URL { library.folder.appendingPathComponent("Texts") }

    // MARK: Repositories

    var repositories: [String] {
        get { UserDefaults.standard.stringArray(forKey: "novel_plugin_repositories") ?? [Self.lnreader] }
        set {
            objectWillChange.send()
            UserDefaults.standard.set(newValue, forKey: "novel_plugin_repositories")
        }
    }

    var updates: [NovelListing] {
        available.filter { listing in installed.contains { $0.id == listing.id && listing.isNewer(than: $0.listing) } }
    }

    func refresh() async {
        isRefreshing = true
        defer { isRefreshing = false }
        var found: [String: NovelListing] = [:]
        for repository in repositories {
            do {
                for listing in try await listings(of: repository) where found[listing.id].map(listing.isNewer) ?? true { found[listing.id] = listing }
            } catch {
                problem = "\(repository): \(error.localizedDescription)"
            }
        }
        available = found.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func listings(of repository: String) async throws -> [NovelListing] {
        guard let url = URL(string: repository), url.scheme?.hasPrefix("http") == true else {
            throw Problem(errorDescription: "This isn't the address of a list of novel extensions.")
        }
        let data = try await Web.data(from: url)
        guard let found = try? JSONDecoder().decode([NovelListing].self, from: data), !found.isEmpty else {
            throw Problem(errorDescription: "This isn't a list of novel extensions.")
        }
        return found
    }

    func addRepository(_ address: String) async {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            _ = try await listings(of: address)
            if !repositories.contains(address) { repositories.append(address) }
            await refresh()
        } catch {
            problem = error.localizedDescription
        }
    }

    // MARK: Plugins

    private func code(of id: Int64) -> URL { folder.appendingPathComponent("\(id).js") }

    func install(_ listing: NovelListing) async {
        guard changing.insert(listing.id).inserted else { return }
        defer { changing.remove(listing.id) }
        do {
            guard let url = URL(lenient: listing.url) else { throw Problem(errorDescription: "The extension has no address.") }
            let source = String(decoding: try await Web.data(from: url), as: UTF8.self)
            try await install(listing, source: source)
        } catch {
            problem = "\(listing.name): \(error.localizedDescription)"
        }
    }

    func install(_ listing: NovelListing, source: String) async throws {
        let runtime = PluginRuntime(code: source, storage: PluginStorage(sourceId: listing.sourceId), configuration: configuration)
        defer { runtime.close() }
        let details = try JSONDecoder().decode(NovelPlugin.Details.self, from: await runtime.describe())
        try Data(source.utf8).write(to: code(of: listing.sourceId), options: .atomic)
        try save(installed.filter { $0.id != listing.id } + [NovelPlugin(listing: listing, details: details)])
        forget(listing.sourceId)
    }

    func updateAll() async { for listing in updates { await install(listing) } }

    func uninstall(_ plugin: NovelPlugin) {
        library.attempt { try save(installed.filter { $0.id != plugin.id }) }
        forget(plugin.sourceId)
        try? FileManager.default.removeItem(at: code(of: plugin.sourceId))
        PluginStorage(sourceId: plugin.sourceId).clear()
    }

    private func save(_ plugins: [NovelPlugin]) throws {
        let sorted = plugins.sorted { $0.listing.name.localizedCaseInsensitiveCompare($1.listing.name) == .orderedAscending }
        try JSONEncoder().encode(sorted).write(to: index, options: .atomic)
        installed = sorted
    }

    /// For when the plugin or its settings changed, which it only reads when it is loaded.
    func forget(_ id: Int64) {
        runtimes.first { $0.id == id }?.runtime.close()
        runtimes.removeAll { $0.id == id }
    }

    func plugin(_ id: Int64) -> NovelPlugin? { installed.first { $0.sourceId == id } }

    /// Names of sources from a backup, which this app may not have.
    private static var remembered: [Int64: String] {
        (UserDefaults.standard.dictionary(forKey: "source_names") as? [String: String] ?? [:]).reduce(into: [:]) { if let id = Int64($1.key) { $0[id] = $1.value } }
    }

    static func remember(_ names: [Int64: String]) {
        let all = remembered.merging(names.filter { !$0.value.isBlank }) { $1 }
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: all.map { (String($0), $1) }), forKey: "source_names")
    }

    func name(of source: Int64) -> String {
        switch source {
        case SourceId.files, SourceId.device: "On this device"
        case SourceId.dropbox: "Dropbox"
        case SourceId.paper: "Paper book"
        default: plugin(source)?.listing.name ?? Self.remembered[source] ?? "Unknown source"
        }
    }

    // MARK: Asking a plugin

    private func runtime(of id: Int64) throws -> PluginRuntime {
        if let position = runtimes.firstIndex(where: { $0.id == id }) {
            let entry = runtimes.remove(at: position)
            runtimes.append(entry)
            return entry.runtime
        }
        guard let source = try? String(contentsOf: code(of: id), encoding: .utf8) else {
            throw Problem(errorDescription: "The extension of this novel isn't installed.")
        }
        let runtime = PluginRuntime(code: source, storage: PluginStorage(sourceId: id), configuration: configuration)
        runtimes.append((id, runtime))
        if runtimes.count > 3 { runtimes.removeFirst().runtime.close() }
        return runtime
    }

    private func ask<T: Decodable & Sendable>(_ type: T.Type, _ id: Int64, _ method: String, _ arguments: [String: Any]) async throws -> T {
        let data = try await runtime(of: id).call(method, arguments)
        return try await Task.detached { try JSONDecoder().decode(T.self, from: data) }.value
    }

    private struct ListedNovel: Decodable, Sendable {
        let name: String
        let path: String
        let cover: JSON?
    }

    enum Listing: Equatable, Hashable { case popular, latest, search(String) }

    /// - Parameter filters: what was chosen, by the key of the filter.
    func novels(of id: Int64, _ listing: Listing, filters: [String: JSON] = [:], page: Int) async throws -> [LibraryItem] {
        let found: [ListedNovel]
        switch listing {
        case let .search(query):
            found = try await ask([ListedNovel].self, id, "search", ["query": query, "page": page])
        case .popular, .latest:
            let chosen = (plugin(id)?.details.filters ?? []).reduce(into: [String: Any]()) { result, field in
                if let value = filters[field.key] { result[field.key] = ["type": field.type ?? "Text", "value": value.any] }
            }
            found = try await ask([ListedNovel].self, id, "popular", ["page": page, "latest": listing == .latest, "filters": chosen])
        }
        var seen = Set<String>()
        return found.filter { seen.insert($0.path).inserted }.map { novel in
            var item = LibraryItem(sourceId: id, url: novel.path, title: novel.name)
            item.type = .novel
            item.cover = Self.cover(novel.cover)
            return item
        }
    }

    private static func cover(_ value: JSON?) -> String? {
        guard let url = value?.string else { return nil }
        if url.hasPrefix("//") { return "https:" + url }
        return url.hasPrefix("http") ? url : nil
    }

    private struct Novel: Decodable, Sendable {
        struct Part: Decodable, Sendable {
            let name: String
            let path: String
            let number: Double?
            let time: Double?
            let scanlator: JSON?
            let url: String
        }

        let name: String?
        let cover: JSON?
        let genres: JSON?
        let summary: JSON?
        let author: JSON?
        let artist: JSON?
        let status: JSON?
        let url: String
        let chapters: [Part]
    }

    private static let statuses = [
        "Ongoing": 1, "Completed": 2, "Licensed": 3, "Publishing Finished": 4, "Cancelled": 5, "On Hiatus": 6, "Inactive": 6,
    ]

    /// Fetches the details and chapters of a novel that is kept in the database.
    /// - Returns: the chapters that are new.
    @discardableResult
    func update(_ item: LibraryItem) async throws -> [Chapter] {
        let novel = try await ask(Novel.self, item.sourceId, "novel", ["path": item.url, "withChapters": true])
        guard var kept = try library.database.item(item.id) else { return [] }
        // What plugins answer when they didn't find the name
        if let name = novel.name, !name.isBlank, name != "Untitled" { kept.title = name }
        kept.author = novel.author?.string
        kept.artist = novel.artist?.string
        kept.summary = novel.summary?.string?.trimmingCharacters(in: .whitespacesAndNewlines)
        kept.genres = (novel.genres?.string ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        kept.status = Self.statuses[novel.status?.string ?? ""] ?? 0
        kept.cover = Self.cover(novel.cover) ?? kept.cover
        kept.link = novel.url
        kept.isInitialized = true
        kept.updatedAt = Date()
        let isFirst = !item.isInitialized
        // Plugins list them in the order they are read
        let parts = Array(novel.chapters.reversed())
        let numbers = ChapterNumbers.recognize(parts.map { ($0.name, $0.number) }, title: kept.title)
        let chapters = zip(parts, numbers).map { part, number in
            Chapter(
                url: part.path, name: part.name.isEmpty ? "Chapter" : part.name, scanlator: part.scanlator?.string, number: number,
                uploadedAt: part.time.flatMap { $0 > 0 ? Date(milliseconds: Int64($0)) : nil }, link: part.url
            )
        }
        let (database, updated) = (library.database, kept)
        let added = try await Task.detached {
            try database.update(updated)
            // Those of a novel that was just found are not news
            return try database.sync(chapters, of: updated.id, now: isFirst ? Date(milliseconds: 0) : Date())
        }.value
        library.refresh(kept.id)
        return isFirst ? [] : added
    }

    // MARK: Text

    func textFile(of chapter: Chapter) -> URL { texts.appendingPathComponent("\(chapter.id).html") }
    private func cacheFile(of chapter: Chapter) -> URL { caches.appendingPathComponent("\(chapter.id).html") }

    private func html(of chapter: Chapter, source: Int64) async throws -> String {
        for file in [textFile(of: chapter), cacheFile(of: chapter)] {
            if let saved = try? String(contentsOf: file, encoding: .utf8) { return saved }
        }
        let html = try await ask(String.self, source, "chapter", ["path": chapter.url])
        guard !html.isBlank else { throw Problem(errorDescription: "The site has no text for this chapter.") }
        try? Data(html.utf8).write(to: cacheFile(of: chapter))
        return html
    }

    private func image(_ source: Int64) -> @Sendable (URL) async -> Data? {
        let plugin = plugin(source)
        let headers = (plugin?.details.imageHeaders ?? [:]).compactMapValues { $0 }
        let site = plugin?.site ?? ""
        return { url in
            var request = URLRequest(url: url)
            request.setValue(site + "/", forHTTPHeaderField: "Referer")
            for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
            return try? await Web.data(for: request)
        }
    }

    func text(of chapter: Chapter, source: Int64) async throws -> NovelText {
        let html = try await html(of: chapter, source: source)
        let image = image(source)
        return try await Task.detached { try NovelText(html: html, base: chapter.link ?? "", getImage: image) }.value
    }

    /// Keeps a chapter with its images inside, to be read without a connection.
    func download(_ chapter: Chapter, source: Int64) async throws {
        var html = try await html(of: chapter, source: source)
        html = await NovelText.withImages(html, base: chapter.link ?? "", getImage: image(source))
        try Data(html.utf8).write(to: textFile(of: chapter), options: .atomic)
        try library.database.setDownloaded(true, of: chapter.id)
    }

    func deleteDownload(of chapter: Chapter) {
        try? FileManager.default.removeItem(at: textFile(of: chapter))
        library.attempt { try library.database.setDownloaded(false, of: chapter.id) }
    }
}
