import SwiftUI

struct YouView: View {
    @EnvironmentObject private var library: LibraryStore
    @AppStorage("appearance") private var appearance = Appearance.system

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
            Section("Appearance") {
                Picker("Theme", selection: $appearance) {
                    ForEach(Appearance.allCases, id: \.self) { Text($0.rawValue.capitalized) }
                }
            }
            .listRowBackground(Palette.card)
            Section("About") {
                LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
                NavigationLink("Credits") { CreditsView() }
            }
            .listRowBackground(Palette.card)
        }
        .scrollContentBackground(.hidden)
    }
}

struct StatisticsView: View {
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        List {
            LabeledContent("In your library", value: "\(library.items.count)")
            LabeledContent("Reading", value: "\(library.reading.count)")
            LabeledContent("Finished", value: "\(library.items.filter(\.isFinished).count)")
            LabeledContent("Time read", value: "\(library.activity.totalMinutes / 60) h \(library.activity.totalMinutes % 60) min")
            LabeledContent("Days in a row", value: "\(library.activity.streak())")
            LabeledContent("Highlights", value: "\(library.highlights.count)")
        }
        .scrollContentBackground(.hidden)
        .background(Palette.background)
        .navigationTitle("Statistics")
    }
}

struct CreditsView: View {
    var body: some View {
        List {
            Text("Mihon and Tachiyomi, the apps Atreides for Android is built from. Apache License 2.0. Copyright © 2015 Javier Tomás, © 2024 Mihon Open Source Project.")
            Text("LNReader, for the text reader. MIT License. Copyright © 2021 Rajarshee Chatterjee.")
            Text("Open English WordNet, for the dictionary. CC BY 4.0. Based on WordNet by Princeton University.")
            Text("SwiftSoup and ZIPFoundation, for reading EPUB files. MIT License.")
            Text("Literata, for titles and text. SIL Open Font License 1.1.")
        }
        .scrollContentBackground(.hidden)
        .background(Palette.background)
        .navigationTitle("Credits")
    }
}
