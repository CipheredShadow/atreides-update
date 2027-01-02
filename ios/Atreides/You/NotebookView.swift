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
            Text([library.items.first { $0.id == highlight.itemId }?.title, highlight.place].compactMap { $0 }.joined(separator: " · "))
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
                Button { library.open(highlight) } label: { HighlightRow(highlight: highlight) }
                    .foregroundStyle(Palette.text)
                    .listRowBackground(Palette.card)
                    .contextMenu {
                        Button("Open in book", systemImage: "book") { library.open(highlight) }
                        ShareLink("Share text", item: text(of: highlight))
                        if let picture = picture(of: highlight) { ShareLink("Share picture", item: picture, preview: SharePreview("Quote", image: picture)) }
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) { library.remove(highlight) }
                        ShareLink(item: text(of: highlight))
                    }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Palette.background)
        .searchable(text: $search)
        .navigationTitle("Notebook")
        .toolbar { if !shown.isEmpty { ShareLink(item: shown.map(text).joined(separator: "\n\n")).accessibilityLabel("Share highlights") } }
    }

    private func source(of highlight: Highlight) -> String {
        let item = library.item(highlight.itemId)
        return [item?.title, item?.author].compactMap { $0 }.joined(separator: ", ")
    }

    private func text(of highlight: Highlight) -> String {
        ["“\(highlight.quote)”", highlight.note, "— \(source(of: highlight))"].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private func picture(of highlight: Highlight) -> Image? {
        let renderer = ImageRenderer(content: VStack(alignment: .leading, spacing: 20) {
            Text(highlight.quote).font(.custom(BookFont.regular, fixedSize: 22)).lineSpacing(6)
            Text(source(of: highlight)).font(.footnote)
        }
        .foregroundStyle(Color(UIColor(rgb: 0x1E1F18))).padding(32).frame(width: 400, alignment: .leading).background(Color(UIColor(rgb: 0xFAF7EE))))
        renderer.scale = 3
        return renderer.uiImage.map(Image.init(uiImage:))
    }
}
