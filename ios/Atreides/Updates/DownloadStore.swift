import Network
import SwiftUI

/// Fetches chapters of novels to read without a connection, one after the other.
@MainActor
final class DownloadStore: ObservableObject {
    struct Entry: Identifiable, Equatable {
        let chapter: Chapter
        let title: String
        let source: Int64
        var problem: String?
        var id: Int64 { chapter.id }
    }

    @Published private(set) var queue: [Entry] = []
    @Published private(set) var current: Int64?
    @Published private(set) var isPaused = false
    @Published private(set) var notice: String?

    private let novels: NovelStore
    private var work: Task<Void, Never>?
    private static let key = "download_queue"
    private let network = NWPathMonitor()

    init(novels: NovelStore) {
        self.novels = novels
        network.start(queue: .global())
        // What was left when the app was closed
        let left = UserDefaults.standard.array(forKey: Self.key) as? [Int64] ?? []
        let chapters = left.compactMap { try? novels.library.database.chapter($0) }.filter { !$0.isDownloaded }
        queue = chapters.compactMap(entry)
        isPaused = !queue.isEmpty
    }

    private func entry(_ chapter: Chapter) -> Entry? {
        novels.library.item(chapter.itemId).map { Entry(chapter: chapter, title: $0.title, source: $0.sourceId) }
    }

    func isQueued(_ chapter: Chapter) -> Bool { queue.contains { $0.id == chapter.id } }

    func add(_ chapters: [Chapter]) {
        queue += chapters.filter { !$0.isDownloaded && !isQueued($0) }.compactMap(entry)
        changed()
        resume()
    }

    func remove(_ id: Int64) {
        queue.removeAll { $0.id == id }
        changed()
    }

    func clear() {
        queue.removeAll()
        changed()
    }

    func pause() {
        isPaused = true
        work?.cancel()
    }

    func resume() {
        isPaused = false
        for index in queue.indices { queue[index].problem = nil }
        guard current == nil else { return }
        work = Task { await run() }
    }

    private func changed() { UserDefaults.standard.set(queue.map(\.id), forKey: Self.key) }

    private func run() async {
        while !isPaused, let next = queue.first(where: { $0.problem == nil }) {
            if network.currentPath.isExpensive, UserDefaults.standard.object(forKey: "download_wifi") as? Bool ?? true {
                isPaused = true
                notice = "Waiting for Wi-Fi. Settings > Library and downloads lets you use mobile data."
                break
            }
            notice = nil
            current = next.id
            do {
                try await novels.download(next.chapter, source: next.source)
                remove(next.id)
                novels.library.refresh(next.chapter.itemId)
            } catch {
                if let index = queue.firstIndex(where: { $0.id == next.id }), !isPaused { queue[index].problem = error.localizedDescription }
            }
            current = nil
            // Sites block those who ask for too much at once
            try? await Task.sleep(nanoseconds: 700_000_000)
        }
        current = nil
    }
}

/// Looks for new chapters of the novels in the library.
@MainActor
final class UpdateStore: ObservableObject {
    struct Failure: Identifiable {
        let item: LibraryItem
        let reason: String
        var id: Int64 { item.id }
    }

    @Published private(set) var progress: (done: Int, total: Int)?
    @Published private(set) var failures: [Failure] = []
    @Published private(set) var found = 0
    @AppStorage("updated_at") private(set) var updatedAt = 0.0

    private let novels: NovelStore
    private let downloads: DownloadStore

    init(novels: NovelStore, downloads: DownloadStore) {
        self.novels = novels
        self.downloads = downloads
    }

    func runIfDue() async {
        let hours = UserDefaults.standard.object(forKey: "update_hours") as? Int ?? 12
        if hours > 0, Date().timeIntervalSince1970 - updatedAt > Double(hours) * 3600 { await run() }
    }

    func run() async {
        guard progress == nil else { return }
        let skipsFinished = UserDefaults.standard.object(forKey: "update_skips_completed") as? Bool ?? true
        let items = novels.library.items.filter { item in
            novels.plugin(item.sourceId) != nil && !(skipsFinished && item.status == 2 && item.chapterCount > 0)
        }
        updatedAt = Date().timeIntervalSince1970
        guard !items.isEmpty else { return }
        failures = []
        found = 0
        progress = (0, items.count)
        defer { progress = nil }
        for (index, item) in items.enumerated() {
            do {
                let added = try await novels.update(item)
                found += added.count
                if UserDefaults.standard.bool(forKey: "download_new"), !added.isEmpty { downloads.add(added.reversed()) }
            } catch {
                failures.append(Failure(item: item, reason: error.localizedDescription))
            }
            progress = (index + 1, items.count)
        }
    }
}
