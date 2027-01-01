import SwiftUI

struct YouView: View {
    @EnvironmentObject private var library: LibraryStore
    @AppStorage("incognito") private var isIncognito = false

    var body: some View {
        List {
            Section {
                NavigationLink { NotebookView() } label: { Label("Notebook", systemImage: "highlighter") }
                NavigationLink { DictionaryView() } label: { Label("Dictionary", systemImage: "character.book.closed") }
                NavigationLink { HistoryView() } label: { Label("History", systemImage: "clock") }
                NavigationLink { DownloadsView() } label: { Label("Downloads", systemImage: "arrow.down.circle") }
                NavigationLink { CategoriesView() } label: { Label("Categories", systemImage: "folder") }
                NavigationLink { StatisticsView() } label: { Label("Statistics", systemImage: "chart.bar") }
            }
            .listRowBackground(Palette.card)
            Section {
                Toggle(isOn: $isIncognito) { Label("Incognito mode", systemImage: "eyeglasses") }
            } footer: {
                Text("While it is on, nothing you read is kept or sent to trackers.")
            }
            .listRowBackground(Palette.card)
            Section { NavigationLink { SettingsView() } label: { Label("Settings", systemImage: "gearshape") } }
                .listRowBackground(Palette.card)
            Section("About") {
                LabeledContent("Version", value: AppUpdate.current)
                UpdateCheck()
                NavigationLink("Credits") { CreditsView() }
            }
            .listRowBackground(Palette.card)
        }
        .scrollContentBackground(.hidden)
    }
}

struct CreditsView: View {
    var body: some View {
        List {
            Text("Mihon and Tachiyomi, the apps Atreides for Android is built from. Apache License 2.0. Copyright © 2015 Javier Tomás, © 2024 Mihon Open Source Project.")
            Text("LNReader, for the text reader. MIT License. Copyright © 2021 Rajarshee Chatterjee.")
            Text("LNReader plugins, for reading novels from websites. MIT License. Copyright © 2022 LNReader.")
            Text("Tsundoku, for the NovelList tracker. Apache License 2.0.")
            Text("Open Library by the Internet Archive, for paper books.")
            Text("Open English WordNet, for the dictionary. CC BY 4.0. Based on WordNet by Princeton University.")
            Text("SwiftSoup and ZIPFoundation, for reading EPUB files. MIT License.")
            Text("Literata, for titles and text. SIL Open Font License 1.1.")
        }
        .scrollContentBackground(.hidden)
        .background(Palette.background)
        .navigationTitle("Credits")
    }
}
