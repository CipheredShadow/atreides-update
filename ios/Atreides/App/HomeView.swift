import SwiftUI

enum HomeTab: String, CaseIterable {
    case today, library, discover, you

    var icon: String {
        switch self {
        case .today: "sun.max"
        case .library: "books.vertical"
        case .discover: "safari"
        case .you: "person"
        }
    }
}

struct HomeView: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var tab = UserDefaults.standard.string(forKey: "tab").flatMap(HomeTab.init) ?? .today

    var body: some View {
        TabView(selection: $tab) {
            page(.today) { TodayView(openDiscover: { tab = .discover }) }
            page(.library) { LibraryView(openDiscover: { tab = .discover }) }
            page(.discover) { DiscoverView() }
            page(.you) { YouView() }
        }
        .tint(Palette.primary)
        .fullScreenCover(item: $library.opened) { opened in
            if opened.item.isPDF {
                PDFReaderView(opened: opened) { library.url(of: opened.item) }
            } else {
                TextReaderView(opened, library: library) { item, _ in
                    let url = library.url(of: item)
                    return try await Task.detached { try EpubText(url: url) }.value
                }
            }
        }
        .alert("Something went wrong", isPresented: Binding(get: { library.problem != nil }, set: { _ in library.problem = nil })) {
            Button("OK") {}
        } message: {
            Text(library.problem ?? "")
        }
        .task {
            await library.addWaitingFiles()
            #if DEBUG
            // For the screenshots
            if let title = UserDefaults.standard.string(forKey: "open") { library.items.first { $0.title == title }.map(library.open) }
            #endif
        }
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
