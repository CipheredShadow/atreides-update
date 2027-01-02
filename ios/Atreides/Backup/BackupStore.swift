import SwiftUI

@MainActor
final class BackupStore: ObservableObject {
    @Published private(set) var isBusy = false
    @Published var message: String?
    @AppStorage("backed_up_at") private(set) var createdAt = 0.0

    private let library: LibraryStore
    private let novels: NovelStore
    /// In the folder that the Files app shows, so that it can be taken elsewhere.
    static let folder = URL.documentsDirectory.appendingPathComponent("Backups")
    private static let kept = 4

    init(library: LibraryStore, novels: NovelStore) {
        self.library = library
        self.novels = novels
    }

    func restore(_ file: URL) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        let isScoped = file.startAccessingSecurityScopedResource()
        defer { if isScoped { file.stopAccessingSecurityScopedResource() } }
        let backup = Backup(database: library.database)
        do {
            let summary = try await Task.detached { try backup.restore(Data(contentsOf: file)) }.value
            NovelStore.remember(summary.sources)
            library.reload()
            message = "Added \(summary.titles) titles with what you read."
            if summary.manga > 0 {
                message! += " \(summary.manga) of them are manga from extensions, which only run on Android. You can see and track them here, but not open their chapters."
            }
        } catch {
            message = error.localizedDescription
        }
    }

    func create() async -> URL? {
        guard !isBusy else { return nil }
        isBusy = true
        defer { isBusy = false }
        let backup = Backup(database: library.database)
        let names = Dictionary(library.items.map { ($0.sourceId, novels.name(of: $0.sourceId)) }, uniquingKeysWith: { first, _ in first })
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm"
        let file = Self.folder.appendingPathComponent("Atreides_\(formatter.string(from: Date())).tachibk")
        do {
            try await Task.detached {
                try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
                try backup.create { names[$0] ?? "" }.write(to: file, options: .atomic)
                let all = try FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)
                    .filter { $0.lastPathComponent.hasPrefix("Atreides_") }.sorted { $0.lastPathComponent > $1.lastPathComponent }
                for old in all.dropFirst(Self.kept) { try FileManager.default.removeItem(at: old) }
            }.value
            createdAt = Date().timeIntervalSince1970
            return file
        } catch {
            message = error.localizedDescription
            return nil
        }
    }

    func createIfDue() async {
        let days = UserDefaults.standard.object(forKey: "backup_days") as? Int ?? 1
        guard days > 0, !library.items.isEmpty, Date().timeIntervalSince1970 - createdAt > Double(days) * 86400 else { return }
        _ = await create()
    }
}
