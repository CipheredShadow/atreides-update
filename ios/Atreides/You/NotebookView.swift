import SwiftUI

struct HighlightRow: View {
    @EnvironmentObject private var library: LibraryStore
    let highlight: Highlight

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(highlight.quote)
                .font(.custom(BookFont.regular, size: 16, relativeTo: .body))
                .padding(.leading, 12)
                .overlay(alignment: .leading) { highlight.tint.color.frame(width: 3) }
            if !highlight.note.isEmpty { Text(highlight.note) }
            Text([library.items.first { $0.id == highlight.itemId }?.title, highlight.chapter].compactMap { $0 }.joined(separator: " · "))
                .font(.caption).foregroundStyle(Palette.secondaryText)
        }
    }
}

struct NotebookView: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var search = ""

    private var shown: [Highlight] {
        library.highlights.reversed().filter { search.isEmpty || "\($0.quote) \($0.note)".localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        List {
            if shown.isEmpty { Text("Select text in a book to highlight it or add a note.").foregroundStyle(Palette.secondaryText) }
            ForEach(shown) { highlight in
                HighlightRow(highlight: highlight)
                    .listRowBackground(Palette.card)
                    .swipeActions {
                        Button("Delete", role: .destructive) { library.remove(highlight) }
                        ShareLink(item: highlight.quote)
                    }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Palette.background)
        .searchable(text: $search)
        .navigationTitle("Notebook")
    }
}
