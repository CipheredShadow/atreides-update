import SwiftUI

@main
struct AtreidesApp: App {
    @StateObject private var library: LibraryStore
    @StateObject private var novels: NovelStore
    @StateObject private var downloads: DownloadStore
    @StateObject private var updater: UpdateStore
    @StateObject private var dropbox: DropboxStore
    @StateObject private var tracking: TrackStore
    @StateObject private var circle: CircleStore
    @StateObject private var paper: PaperStore
    @StateObject private var backups: BackupStore
    @StateObject private var lock = AppLock()
    @Environment(\.scenePhase) private var phase
    @AppStorage("hide_in_switcher") private var hides = false
    @AppStorage("accent") private var accent = Accent.leaf
    @AppStorage("appearance") private var appearance = Appearance.system

    init() {
        NavigationLook.apply()
        let library = LibraryStore()
        let novels = NovelStore(library: library)
        let downloads = DownloadStore(novels: novels)
        let tracking = TrackStore(library: library)
        library.onRead = { [weak tracking] in tracking?.wasRead($0) }
        library.onFinished = { [weak novels] chapters in
            if UserDefaults.standard.bool(forKey: "delete_read") { chapters.filter(\.isDownloaded).forEach { novels?.deleteDownload(of: $0) } }
        }
        _paper = StateObject(wrappedValue: PaperStore(library: library))
        _backups = StateObject(wrappedValue: BackupStore(library: library, novels: novels))
        _dropbox = StateObject(wrappedValue: DropboxStore(library: library))
        _circle = StateObject(wrappedValue: CircleStore(library: library))
        _tracking = StateObject(wrappedValue: tracking)
        _library = StateObject(wrappedValue: library)
        _novels = StateObject(wrappedValue: novels)
        _downloads = StateObject(wrappedValue: downloads)
        _updater = StateObject(wrappedValue: UpdateStore(novels: novels, downloads: downloads))
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                // Colors are only read when a screen is made
                .id(accent)
                .environmentObject(library)
                .environmentObject(novels)
                .environmentObject(downloads)
                .environmentObject(updater)
                .environmentObject(dropbox)
                .environmentObject(tracking)
                .environmentObject(circle)
                .environmentObject(paper)
                .environmentObject(backups)
                .environmentObject(lock)
                .onChange(of: phase) { phase in
                    if phase == .background { lock.left() } else if phase == .active { lock.returned() }
                    lock.cover(hides && phase != .active)
                }
                .task {
                    lock.cover()
                    tracking.wasRead()
                    await updater.runIfDue()
                    await backups.createIfDue()
                }
                .preferredColorScheme(appearance.colorScheme)
                .onOpenURL { url in
                    switch url.pathExtension.lowercased() {
                    case "json": circle.add(url)
                    case "tachibk": Task { await backups.restore(url) }
                    default: Task { await library.add([url]) }
                    }
                }
        }
    }
}

enum Appearance: String, CaseIterable {
    case system, light, dark

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
