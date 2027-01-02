import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var library: LibraryStore
    @AppStorage("library_type") private var type = ContentType.book
    @AppStorage("library_circle") private var showsCircle = false
    @AppStorage("library_sort") private var sort = LibrarySort.title
    @AppStorage("library_reversed") private var isReversed = false
    @AppStorage("library_filter") private var filter = LibraryFilter.all
    @State private var category: Int64?
    @State private var search = ""
    @State private var removing: LibraryItem?
    @State private var categorizing: LibraryItem?
    let openDiscover: () -> Void

    private var shown: [LibraryItem] {
        let found = library.items
            .filter { $0.type == type && filter.includes($0) }
            .filter { item in category.map { library.categoriesByItem[item.id]?.contains($0) == true } ?? true }
            .filter { search.isEmpty || "\($0.title) \($0.author ?? "") \($0.genres.joined(separator: " "))".localizedCaseInsensitiveContains(search) }
        return sort.sorted(found, isReversed: isReversed)
    }

    private var isNarrowed: Bool { !search.isEmpty || filter != .all || category != nil }

    var body: some View {
        ScrollView {
            Picker("Type", selection: Binding(get: { showsCircle ? nil : type }, set: { chosen in
                showsCircle = chosen == nil
                if let chosen { type = chosen }
            })) {
                ForEach(ContentType.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                Text("Circle").tag(ContentType?.none)
            }
            .pickerStyle(.segmented)
            .padding(.bottom)
            if showsCircle { CircleView() } else { titles }
        }
        .contentMargin()
        .searchable(text: $search)
        .toolbar { if !showsCircle { order } }
        .sheet(item: $categorizing) { CategoryPicker(item: $0) }
        .confirmationDialog(
            "Remove “\(removing?.title ?? "")”?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) { removing.map(library.remove) }
        } message: {
            Text("Files on this device are deleted from this app.")
        }
    }

    @ViewBuilder
    private var titles: some View {
        if !library.categories.isEmpty { categories }

        if shown.isEmpty {
            VStack(spacing: 12) {
                Text(isNarrowed ? "Nothing found" : "No \(type.title.lowercased()) yet").font(.sectionTitle)
                if isNarrowed {
                    Button("Show everything") {
                        search = ""
                        filter = .all
                        category = nil
                    }
                    .buttonStyle(PrimaryButton())
                } else {
                    Button("Open Discover", action: openDiscover).buttonStyle(PrimaryButton())
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 80)
        }
        ItemGrid(items: shown, subtitle: \.progressText) { actions(for: $0) }
    }

    private var order: some View {
        Menu {
            Picker("Show", selection: $filter) { ForEach(LibraryFilter.allCases, id: \.self) { Text($0.name) } }
            Picker("Sort by", selection: $sort) { ForEach(LibrarySort.allCases, id: \.self) { Text($0.name) } }
            Toggle("Reverse order", isOn: $isReversed)
        } label: {
            Image(systemName: filter == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
        }
        .accessibilityLabel("Filter and sort")
    }

    private var categories: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                chip("All", nil)
                ForEach(library.categories) { chip($0.name, $0.id) }
            }
        }
        .padding(.bottom)
    }

    private func chip(_ name: String, _ id: Int64?) -> some View {
        Button(name) { category = id }
            .font(.subheadline.weight(category == id ? .semibold : .regular))
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(category == id ? Palette.selected : Palette.card, in: Capsule())
            .buttonStyle(.plain)
            .accessibilityAddTraits(category == id ? .isSelected : [])
    }

    @ViewBuilder
    private func actions(for item: LibraryItem) -> some View {
        Button(item.openedAt == nil ? "Start reading" : "Continue") { library.open(item) }
        Button("Categories") { categorizing = item }
        Menu("Change type") {
            ForEach(ContentType.allCases, id: \.self) { type in
                Button(type.title) { library.update(item.id) { $0.type = type } }
            }
        }
        Menu("Rate") {
            ForEach((1...10).reversed(), id: \.self) { half in
                Button("\((Double(half) / 2).formatted()) stars") { library.update(item.id) { $0.halfStars = half } }
            }
        }
        Button(item.isFinished ? "Mark as not finished" : "Mark as finished") { library.setFinished(!item.isFinished, item) }
        Button("Remove", role: .destructive) { removing = item }
    }
}

extension View {
    func contentMargin() -> some View { padding(.horizontal).frame(maxWidth: 900).frame(maxWidth: .infinity) }
}
