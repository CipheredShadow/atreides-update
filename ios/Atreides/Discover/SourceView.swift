import SwiftUI

struct ItemGrid<Actions: View>: View {
    let items: [LibraryItem]
    var subtitle: (LibraryItem) -> String? = { _ in nil }
    var onEnd: () -> Void = {}
    @ViewBuilder var actions: (LibraryItem) -> Actions

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 14, alignment: .top)], spacing: 20) {
            ForEach(items, id: \.gridId) { item in
                NavigationLink { TitleView(item) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        CoverView(item: item)
                        Text(item.title).font(.subheadline.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading)
                        if let text = subtitle(item) { Text(text).font(.caption).foregroundStyle(Palette.secondaryText) }
                    }
                }
                .buttonStyle(.plain)
                .contextMenu { actions(item) }
                .onAppear { if item.gridId == items.last?.gridId { onEnd() } }
            }
        }
    }
}

extension LibraryItem {
    var gridId: String { "\(sourceId)/\(url)" }
}

/// The novels of one plugin.
struct SourceView: View {
    @EnvironmentObject private var novels: NovelStore
    @EnvironmentObject private var library: LibraryStore
    let source: Int64
    @State private var listing: NovelStore.Listing
    @State private var items: [LibraryItem] = []
    @State private var page = 0
    @State private var isLoading = false
    @State private var hasMore = true
    @State private var problem: String?
    @State private var search: String
    @State private var filters: [String: JSON] = [:]
    @State private var isFiltering = false
    @State private var browser: WebPageLink?

    init(source: Int64, search: String = "") {
        self.source = source
        _search = State(initialValue: search)
        _listing = State(initialValue: search.isEmpty ? .popular : .search(search))
    }

    private var plugin: NovelPlugin? { novels.plugin(source) }

    var body: some View {
        ScrollView {
            if case .search = listing {} else {
                Picker("List", selection: $listing) {
                    Text("Popular").tag(NovelStore.Listing.popular)
                    Text("Latest").tag(NovelStore.Listing.latest)
                }
                .pickerStyle(.segmented)
                .padding(.bottom)
            }
            ItemGrid(items: items, subtitle: { item in isKept(item) ? "In library" : nil }, onEnd: { Task { await loadMore() } }) { item in
                if !isKept(item) { Button("Add to library") { add(item) } }
            }
            if isLoading { ProgressView().padding(40) }
            if let problem {
                VStack(spacing: 12) {
                    Text(problem).multilineTextAlignment(.center)
                    Button("Try again") { Task { await loadMore() } }.buttonStyle(PrimaryButton())
                    if let url = plugin.flatMap({ URL(string: $0.site) }) { Button("Open the site") { browser = .init(url: url) } }
                }
                .padding(.vertical, 40)
            } else if items.isEmpty, !isLoading, !hasMore {
                Text("Nothing found").font(.sectionTitle).padding(.top, 60)
            }
        }
        .contentMargin()
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle(plugin?.listing.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search)
        .onSubmit(of: .search) { listing = .search(search) }
        .onChange(of: search) { if $0.isEmpty, case .search = listing { listing = .popular } }
        .task(id: listing) { await restart() }
        .toolbar {
            if plugin?.details.filters.isEmpty == false {
                Button { isFiltering = true } label: { Image(systemName: "line.3.horizontal.decrease.circle") }.accessibilityLabel("Filter")
            }
            if let url = plugin.flatMap({ URL(string: $0.site) }) {
                Button { browser = .init(url: url) } label: { Image(systemName: "globe") }.accessibilityLabel("Open the site")
            }
        }
        .sheet(isPresented: $isFiltering) {
            NavigationStack {
                Form { PluginForm(fields: plugin?.details.filters ?? [], values: $filters) }
                    .navigationTitle("Filter")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Reset") { filters = [:] } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Show") {
                                isFiltering = false
                                search = ""
                                if listing == .popular { Task { await restart() } } else { listing = .popular }
                            }
                        }
                    }
            }
        }
        .sheet(item: $browser) { link in WebSheet(link: link) { Task { await restart() } } }
    }

    private func isKept(_ item: LibraryItem) -> Bool { library.items.contains { $0.gridId == item.gridId } }

    private func add(_ item: LibraryItem) {
        library.attempt {
            let kept = try library.database.keep(item)
            library.setInLibrary(true, kept)
            Task { _ = try? await novels.update(kept) }
        }
    }

    private func restart() async {
        items = []
        page = 0
        hasMore = true
        isLoading = false
        await loadMore()
    }

    private func loadMore() async {
        guard hasMore, !isLoading else { return }
        isLoading = true
        problem = nil
        let asked = listing
        do {
            let found = try await novels.novels(of: source, asked, filters: filters, page: page + 1)
            guard asked == listing, !Task.isCancelled else { return }
            let known = Set(items.map(\.url))
            // Plugins don't tell which page is the last, and some sites repeat it forever
            let new = found.filter { !known.contains($0.url) }
            items += new
            page += 1
            hasMore = !new.isEmpty
        } catch {
            guard asked == listing, !Task.isCancelled else { return }
            problem = error.localizedDescription
        }
        isLoading = false
    }
}

/// Searches all installed plugins at once.
struct SearchAllView: View {
    private struct Result: Identifiable {
        let plugin: NovelPlugin
        var items: [LibraryItem]?
        var problem: String?
        var id: String { plugin.id }
    }

    @EnvironmentObject private var novels: NovelStore
    @State var search = ""
    @State private var results: [Result] = []
    @State private var work: Task<Void, Never>?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                if results.isEmpty { Text("Search the novels of every extension you installed.").foregroundStyle(Palette.secondaryText) }
                ForEach(results) { result in
                    VStack(alignment: .leading, spacing: 8) {
                        NavigationLink { SourceView(source: result.plugin.sourceId, search: search) } label: {
                            HStack {
                                Text(result.plugin.listing.name).font(.sectionTitle)
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(Palette.secondaryText)
                            }
                        }
                        .buttonStyle(.plain)
                        if let problem = result.problem {
                            Text(problem).font(.footnote).foregroundStyle(Palette.secondaryText)
                        } else if let items = result.items {
                            if items.isEmpty { Text("Nothing found").font(.footnote).foregroundStyle(Palette.secondaryText) }
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(alignment: .top, spacing: 14) {
                                    ForEach(items, id: \.gridId) { item in
                                        NavigationLink { TitleView(item) } label: {
                                            VStack(alignment: .leading) {
                                                CoverView(item: item)
                                                Text(item.title).font(.footnote).lineLimit(2).multilineTextAlignment(.leading)
                                            }
                                            .frame(width: 96)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        } else {
                            ProgressView()
                        }
                    }
                }
            }
            .padding(.vertical)
        }
        .contentMargin()
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle("Search all")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always))
        .onSubmit(of: .search) {
            work?.cancel()
            work = Task { await run(search) }
        }
        .task { if !search.isEmpty, results.isEmpty { await run(search) } }
        .onDisappear { if results.allSatisfy({ $0.items != nil || $0.problem != nil }) { work?.cancel() } }
    }

    private func run(_ query: String) async {
        results = novels.installed.map { Result(plugin: $0) }
        // One after the other, since an engine is loaded for each
        for plugin in novels.installed {
            guard !Task.isCancelled else { return }
            var result = Result(plugin: plugin)
            do { result.items = try await novels.novels(of: plugin.sourceId, .search(query), page: 1) } catch { result.problem = error.localizedDescription }
            guard !Task.isCancelled, let index = results.firstIndex(where: { $0.id == plugin.id }) else { return }
            results[index] = result
        }
    }
}
