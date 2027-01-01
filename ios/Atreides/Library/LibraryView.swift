import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var library: LibraryStore
    @AppStorage("libraryType") private var type = ContentType.book
    @State private var search = ""
    @State private var removing: LibraryItem?
    let openDiscover: () -> Void

    private var shown: [LibraryItem] {
        library.items
            .filter { $0.type == type }
            .filter { search.isEmpty || "\($0.title) \($0.author ?? "")".localizedCaseInsensitiveContains(search) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    var body: some View {
        ScrollView {
            Picker("Type", selection: $type) {
                ForEach(ContentType.allCases, id: \.self) { Text($0.title) }
            }
            .pickerStyle(.segmented)
            .padding(.bottom)

            if shown.isEmpty {
                VStack(spacing: 12) {
                    Text(search.isEmpty ? "No \(type.title.lowercased()) yet" : "Nothing found").font(.sectionTitle)
                    if search.isEmpty { Button("Add books", action: openDiscover).buttonStyle(PrimaryButton()) }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 80)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 14, alignment: .top)], spacing: 20) {
                ForEach(shown) { item in
                    Button { library.open(item) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            CoverView(item: item)
                            Text(item.title).font(.subheadline.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading)
                            Text(item.finishedAt == nil ? "\(item.percent)% read" : "Finished")
                                .font(.caption).foregroundStyle(Palette.secondaryText)
                        }
                    }
                    .buttonStyle(.plain)
                    .contextMenu { actions(for: item) }
                }
            }
        }
        .contentMargin()
        .searchable(text: $search)
        .confirmationDialog(
            "Remove “\(removing?.title ?? "")”?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) { removing.map(library.remove) }
        } message: {
            Text("The book and its highlights are deleted from this app.")
        }
    }

    @ViewBuilder
    private func actions(for item: LibraryItem) -> some View {
        Menu("Change type") {
            ForEach(ContentType.allCases, id: \.self) { type in
                Button(type.title) { library.update(item.id) { $0.type = type } }
            }
        }
        Menu("Rate") {
            ForEach(Array(stride(from: 5.0, through: 0.5, by: -0.5)), id: \.self) { stars in
                Button("\(stars.formatted()) stars") { library.update(item.id) { $0.rating = stars } }
            }
        }
        if item.finishedAt == nil {
            Button("Mark as finished") { library.update(item.id) { $0.finishedAt = Date() } }
        } else {
            Button("Mark as not finished") { library.update(item.id) { $0.finishedAt = nil } }
        }
        Button("Remove", role: .destructive) { removing = item }
    }
}

extension View {
    func contentMargin() -> some View { padding(.horizontal).frame(maxWidth: 900).frame(maxWidth: .infinity) }
}
