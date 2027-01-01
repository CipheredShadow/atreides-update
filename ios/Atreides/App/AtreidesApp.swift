import SwiftUI

@main
struct AtreidesApp: App {
    @StateObject private var library: LibraryStore
    @StateObject private var novels: NovelStore
    @StateObject private var downloads: DownloadStore
    @StateObject private var updater: UpdateStore
    @StateObject private var dropbox: DropboxStore
    @StateObject private var tracking: TrackStore
    @AppStorage("appearance") private var appearance = Appearance.system

    init() {
        NavigationLook.apply()
        let library = LibraryStore()
        let novels = NovelStore(library: library)
        let downloads = DownloadStore(novels: novels)
        let tracking = TrackStore(library: library)
        library.onRead = { [weak tracking] in tracking?.wasRead($0) }
        _dropbox = StateObject(wrappedValue: DropboxStore(library: library))
        _tracking = StateObject(wrappedValue: tracking)
        _library = StateObject(wrappedValue: library)
        _novels = StateObject(wrappedValue: novels)
        _downloads = StateObject(wrappedValue: downloads)
        _updater = StateObject(wrappedValue: UpdateStore(novels: novels, downloads: downloads))
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(library)
                .environmentObject(novels)
                .environmentObject(downloads)
                .environmentObject(updater)
                .environmentObject(dropbox)
                .environmentObject(tracking)
                .task {
                    tracking.wasRead()
                    await updater.runIfDue()
                }
                .preferredColorScheme(appearance.colorScheme)
                .onOpenURL { url in Task { await library.add([url]) } }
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
