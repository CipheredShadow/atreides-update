import SwiftUI

enum HomeTab: String, CaseIterable {
    case today, library, updates, discover, you

    var icon: String {
        switch self {
        case .today: "sun.max"
        case .library: "books.vertical"
        case .updates: "bell"
        case .discover: "safari"
        case .you: "person"
        }
    }
}

struct HomeView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var novels: NovelStore
    @EnvironmentObject private var dropbox: DropboxStore
    @EnvironmentObject private var circle: CircleStore
    @EnvironmentObject private var backups: BackupStore
    @AppStorage("keep_screen_on") private var keepsScreenOn = true
    @State private var isNew = false
    @State private var tab = UserDefaults.standard.string(forKey: "tab").flatMap(HomeTab.init) ?? .today

    #if DEBUG
    @State private var shown: String?

    @ViewBuilder private var screenshot: some View {
        switch shown {
        case "settings": SettingsView()
        case "backup": DataSettings()
        case "statistics": StatisticsView()
        case "paper": PaperBooksView()
        case "extensions": NovelExtensionsView()
        case "tracking": TrackingSettings()
        default: if let item = library.items.first(where: { $0.title == shown }) { TitleView(item) }
        }
    }
    #endif

    var body: some View {
        TabView(selection: $tab) {
            page(.today) { TodayView(openDiscover: { tab = .discover }) }
            page(.library) { LibraryView(openDiscover: { tab = .discover }) }
            page(.updates) { UpdatesView() }
            page(.discover) { DiscoverView() }
            page(.you) { YouView() }
        }
        .tint(Palette.primary)
        .sheet(isPresented: $isNew) { WelcomeView() }
        .fullScreenCover(item: $library.opened) { opened in
            if opened.item.sourceId == SourceId.paper {
                PaperReadingView(opened: opened)
            } else if opened.item.sourceId == SourceId.files {
                MangaReaderView(opened, library: library, page: circle.circle?.threads.first { $0.id == opened.thread }?.anchor?.page?.index)
            } else if opened.item.isPDF {
                PDFReaderView(opened: opened) {
                    opened.item.sourceId == SourceId.dropbox ? try await dropbox.open(opened.item) : library.url(of: opened.item)
                }
            } else {
                TextReaderView(opened, library: library, circle: circle) { item, chapter in
                    if !item.isFile { return try await novels.text(of: chapter, source: item.sourceId) }
                    let url = item.sourceId == SourceId.dropbox ? try await dropbox.open(item) : library.url(of: item)
                    return try await Task.detached { try EpubText(url: url) }.value
                }
            }
        }
        .alert("Something went wrong", isPresented: Binding(get: { library.problem != nil }, set: { _ in library.problem = nil })) {
            Button("OK") {}
        } message: {
            Text(library.problem ?? "")
        }
        .onChange(of: library.opened?.id) { UIApplication.shared.isIdleTimerDisabled = $0 != nil && keepsScreenOn }
        .alert("Backup", isPresented: Binding(get: { backups.message != nil }, set: { if !$0 { backups.message = nil } })) {
            Button("OK") {}
        } message: {
            Text(backups.message ?? "")
        }
        .alert("Circle", isPresented: Binding(get: { circle.message != nil }, set: { if !$0 { circle.message = nil } })) {
            Button("OK") {}
        } message: {
            Text(circle.message ?? "")
        }
        .alert("Let \(circle.asking?.member.name ?? "") in?", isPresented: Binding(get: { circle.asking != nil }, set: { if !$0 { circle.asking = nil } }), presenting: circle.asking) { page in
            Button("Cancel", role: .cancel) {}
            Button("Add") { circle.accept(page) }
        } message: { _ in
            Text("Add them only if this file came from your friend. They join your Circle on this phone.")
        }
        .task {
            isNew = !UserDefaults.standard.bool(forKey: "welcomed") && library.items.isEmpty
            await library.addWaitingFiles()
            #if DEBUG
            // For the screenshots
            let named = library.items.first { $0.title == UserDefaults.standard.string(forKey: "open") }
            if let item = named {
                if UserDefaults.standard.bool(forKey: "in_circle") { library.openInCircle(item) } else { library.open(item) }
            }
            shown = UserDefaults.standard.string(forKey: "show")
            #endif
        }
        #if DEBUG
        .sheet(isPresented: Binding(get: { shown != nil }, set: { if !$0 { shown = nil } })) { NavigationStack { screenshot }.tint(Palette.primary) }
        #endif
    }

    private func page(_ tab: HomeTab, @ViewBuilder content: () -> some View) -> some View {
        NavigationStack {
            content()
                .foregroundStyle(Palette.text)
                .background(Palette.background.ignoresSafeArea())
                .navigationTitle(tab.rawValue.capitalized)
        }
        .tabItem { Label(tab.rawValue.capitalized, systemImage: tab.icon) }
        .tag(tab)
    }
}
