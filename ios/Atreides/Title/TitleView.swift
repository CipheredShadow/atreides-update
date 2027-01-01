import SwiftUI

/// Everything about one manga, novel or book.
struct TitleView: View {
    private enum Sheet: Identifiable {
        case categories, notes, tracking, circle, move, browser(WebPageLink)
        var id: String {
            switch self {
            case .categories: "categories"
            case .notes: "notes"
            case .tracking: "tracking"
            case .circle: "circle"
            case .move: "move"
            case let .browser(link): link.url.absoluteString
            }
        }
    }

    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var novels: NovelStore
    @EnvironmentObject private var downloads: DownloadStore
    @EnvironmentObject private var paper: PaperStore
    @State private var item: LibraryItem
    @State private var chapters: [Chapter] = []
    @State private var selected = Set<Int64>()
    @State private var editing = EditMode.inactive
    @State private var isLoading = false
    @State private var problem: String?
    @State private var showsAll = false
    @State private var isRemoving = false
    @State private var isDoubling = false
    @State private var sheet: Sheet?
    @Environment(\.dismiss) private var dismiss

    init(_ item: LibraryItem) { _item = State(initialValue: item) }

    private var filter: ChapterFilter { ChapterFilter(flags: item.chapterFlags) }
    private var shown: [Chapter] { filter.apply(to: chapters) }
    private var isNovelSource: Bool { NovelSourceId.contains(item.sourceId) }
    private var marked: [Chapter] { chapters.filter { selected.contains($0.id) } }

    var body: some View {
        List(selection: $selected) {
            Group {
                header
                actions
                if let problem { failure(problem) }
                if item.needsAndroid { Text("This comes from an Android extension, which an iPhone can't run. You can track it here, but read it on Android or from CBZ files.").font(.subheadline).card() }
                details
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .selectionDisabledIfPossible()
            if item.type != .book || chapters.count > 1 { chapterList }
        }
        .listStyle(.plain)
        .environment(\.editMode, $editing)
        .scrollContentBackground(.hidden)
        .background(Palette.background)
        .navigationTitle(editing == .active ? "\(selected.count) selected" : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .refreshable { await update() }
        .task { await load() }
        .onReceive(library.objectWillChange.debounce(for: .milliseconds(150), scheduler: RunLoop.main)) { _ in reload() }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .categories: CategoryPicker(item: item)
            case .notes: NotesEditor(item: item)
            case .tracking: TrackingView(item: item)
            case .move: MoveView(item: item)
            case .circle: ShareToCircleView(title: .init(item))
            case let .browser(link): WebSheet(link: link) { Task { await update() } }
            }
        }
        .confirmationDialog("You already have “\(item.title)” in your library.", isPresented: $isDoubling, titleVisibility: .visible) {
            Button("Add it anyway") { library.setInLibrary(true, item) }
        }
        .confirmationDialog("Remove “\(item.title)”?", isPresented: $isRemoving, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                library.remove(item)
                if item.isFile { dismiss() }
            }
        } message: {
            Text(item.sourceId == SourceId.device || item.sourceId == SourceId.files
                ? "The file and its highlights are deleted from this app." : "What you read is kept, in case you add it again.")
        }
    }

    // MARK: Parts

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            CoverView(item: item).frame(width: 120)
            VStack(alignment: .leading, spacing: 6) {
                Text(item.title).font(.sectionTitle).textSelection(.enabled)
                if let author = item.author, !author.isBlank { Text(author).font(.subheadline).foregroundStyle(Palette.secondaryText) }
                Text([item.type == .book ? "" : LibraryItem.statuses[min(max(item.status, 0), 8)], novels.name(of: item.sourceId)].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.footnote).foregroundStyle(Palette.secondaryText)
                if item.addedAt != nil { Text(item.progressText).font(.footnote.weight(.semibold)).foregroundStyle(Palette.primary) }
                StarRating(halfStars: item.halfStars) { stars in library.update(item.id) { $0.halfStars = stars } }
            }
        }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !chapters.isEmpty {
                Button { library.open(item) } label: {
                    Text(item.openedAt == nil ? "Start reading" : item.isFinished ? "Read again" : "Continue").frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButton())
            }
            HStack {
                if item.addedAt == nil {
                    action("Add to library", "plus") {
                        // The same title is easily added twice from two sources
                        if !isDoubling, library.items.contains(where: { $0.type == item.type && CirclePage.Title($0).key == CirclePage.Title(item).key }) {
                            isDoubling = true
                            return
                        }
                        library.setInLibrary(true, item)
                        if !library.categories.isEmpty { sheet = .categories }
                    }
                } else {
                    action("In library", "checkmark") { isRemoving = true }
                }
                action("Tracking", "arrow.triangle.2.circlepath") { sheet = .tracking }
                action("Notes", item.notes.isEmpty ? "square.and.pencil" : "note.text") { sheet = .notes }
                if let url = item.link.flatMap(URL.init(string:)) { action("Website", "globe") { sheet = .browser(.init(url: url)) } }
            }
        }
    }

    private func action(_ name: String, _ icon: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.title3)
                Text(name).font(.caption).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(.borderless)
    }

    private func failure(_ problem: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(problem)
            HStack {
                Button("Try again") { Task { await update() } }
                if let url = (item.link ?? novels.plugin(item.sourceId)?.site).flatMap(URL.init(string:)) {
                    Button("Open the site") { sheet = .browser(.init(url: url)) }
                }
            }
            .buttonStyle(.bordered)
        }
        .card()
    }

    @ViewBuilder
    private var details: some View {
        if let summary = item.summary, !summary.isBlank {
            VStack(alignment: .leading, spacing: 6) {
                Text(summary).lineLimit(showsAll ? nil : 4)
                Button(showsAll ? "Show less" : "Show more") { withAnimation { showsAll.toggle() } }.font(.footnote.weight(.semibold)).buttonStyle(.borderless)
            }
        }
        if !item.genres.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(item.genres, id: \.self) { genre in
                        Text(genre).font(.caption).padding(.horizontal, 10).padding(.vertical, 6).background(Palette.selected, in: Capsule())
                    }
                }
            }
        }
        if !item.notes.isEmpty { Text(item.notes).card() }
    }

    @ViewBuilder
    private var chapterList: some View {
        Section {
            ForEach(shown) { chapter in
                ChapterRow(chapter: chapter, countsPages: item.type == .manga, isQueued: downloads.isQueued(chapter))
                    .contentShape(Rectangle())
                    .onTapGesture { if editing == .inactive { library.open(chapter, of: item) } }
                    .listRowBackground(Color.clear)
                    .swipeActions(edge: .leading) {
                        Button(chapter.isRead ? "Unread" : "Read") { library.setRead(!chapter.isRead, [chapter]) }.tint(Palette.primary)
                    }
                    .swipeActions {
                        if isNovelSource { downloadButton(chapter) }
                        Button(chapter.isBookmarked ? "Remove bookmark" : "Bookmark") {
                            library.attempt { try library.database.setBookmarked(!chapter.isBookmarked, of: chapter.id) }
                            reload()
                        }
                        .tint(Palette.accent)
                    }
                    .accessibilityAddTraits(.isButton)
            }
        } header: {
            HStack {
                Text(chapters.count == 1 ? "1 chapter" : "\(chapters.count) chapters").font(.sectionTitle).foregroundStyle(Palette.text)
                Spacer()
                if isLoading { ProgressView() }
            }
            .textCase(nil)
        }
    }

    @ViewBuilder
    private func downloadButton(_ chapter: Chapter) -> some View {
        if chapter.isDownloaded {
            Button("Delete download", role: .destructive) {
                novels.deleteDownload(of: chapter)
                reload()
            }
        } else {
            Button("Download") { downloads.add([chapter]) }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            if editing == .active {
                Button("Done") { stopSelecting() }
            } else {
                Menu {
                    if item.type != .book {
                        filterMenu
                        Button("Select chapters", systemImage: "checkmark.circle") { editing = .active }
                        if isNovelSource { downloadMenu }
                    }
                    Button("Share to Circle", systemImage: "person.2") { sheet = .circle }
                    if item.addedAt != nil {
                        Button("Categories", systemImage: "folder") { sheet = .categories }
                        if !item.isFile, item.sourceId != SourceId.paper { Button("Move to another source", systemImage: "arrow.right.arrow.left") { sheet = .move } }
                        Button(item.isFinished ? "Mark as not finished" : "Mark as finished", systemImage: "checkmark") { library.setFinished(!item.isFinished, item) }
                    }
                    Picker("Type", selection: Binding(get: { item.type }, set: { type in library.update(item.id) { $0.type = type } })) {
                        ForEach(ContentType.allCases, id: \.self) { Text($0.single) }
                    }
                    .pickerStyle(.menu)
                    if let link = item.link.flatMap(URL.init(string:)) { ShareLink("Share the link", item: link) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("More")
            }
        }
        ToolbarItemGroup(placement: .bottomBar) {
            if editing == .active {
                Button("Read") { finish { library.setRead(true, $0) } }
                Spacer()
                Button("Unread") { finish { library.setRead(false, $0) } }
                Spacer()
                Button("Earlier ones read") {
                    finish { marked in
                        guard let newest = marked.map(\.order).min() else { return }
                        library.setRead(true, chapters.filter { $0.order >= newest })
                    }
                }
                if isNovelSource {
                    Spacer()
                    Button("Download") { finish { downloads.add($0.sorted { $0.order > $1.order }) } }
                }
            }
        }
    }

    private var filterMenu: some View {
        Menu("Filter and sort", systemImage: filter.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle") {
            Toggle("Oldest first", isOn: bind(\.isAscending))
            Toggle("Only unread", isOn: bind(\.onlyUnread))
            if isNovelSource { Toggle("Only downloaded", isOn: bind(\.onlyDownloaded)) }
            Toggle("Only bookmarked", isOn: bind(\.onlyBookmarked))
        }
    }

    private var downloadMenu: some View {
        Menu("Download", systemImage: "arrow.down.circle") {
            let unread = Array(chapters.reversed().filter { !$0.isRead && !$0.isDownloaded })
            Button("Next chapter") { downloads.add(Array(unread.prefix(1))) }
            Button("Next 10 chapters") { downloads.add(Array(unread.prefix(10))) }
            Button("Unread chapters") { downloads.add(unread) }
            Button("All chapters") { downloads.add(chapters.reversed().filter { !$0.isDownloaded }) }
            Button("Delete downloads", role: .destructive) {
                chapters.filter(\.isDownloaded).forEach(novels.deleteDownload)
                reload()
            }
        }
    }

    private func bind(_ path: WritableKeyPath<ChapterFilter, Bool>) -> Binding<Bool> {
        Binding(get: { filter[keyPath: path] }, set: { isOn in
            var changed = filter
            changed[keyPath: path] = isOn
            library.update(item.id) { $0.chapterFlags = changed.flags }
            reload()
        })
    }

    private func finish(_ run: ([Chapter]) -> Void) {
        run(marked)
        stopSelecting()
        reload()
    }

    private func stopSelecting() {
        selected = []
        editing = .inactive
    }

    // MARK: Data

    private func load() async {
        if item.id == 0 { library.attempt { item = try library.database.keep(item) } }
        reload()
        if item.sourceId == SourceId.paper { await paper.addSummary(to: item) }
        if isNovelSource, !item.isInitialized || chapters.isEmpty { await update() }
    }

    private func reload() {
        guard item.id != 0, let current = library.item(item.id) else { return }
        item = current
        chapters = library.chapters(of: item)
    }

    private func update() async {
        guard isNovelSource, !isLoading else { return }
        isLoading = true
        problem = nil
        do {
            try await novels.update(item)
        } catch is CancellationError {
        } catch {
            problem = error.localizedDescription
        }
        isLoading = false
        reload()
    }
}

private extension View {
    @ViewBuilder
    func selectionDisabledIfPossible() -> some View {
        if #available(iOS 17, *) { selectionDisabled() } else { self }
    }
}

struct ChapterRow: View {
    let chapter: Chapter
    let countsPages: Bool
    let isQueued: Bool

    private var info: String {
        let place = chapter.lastPlace > 0 && !chapter.isRead 
            ? countsPages ? "Page \(chapter.lastPlace + 1)" : "\(chapter.lastPlace * 100 / TextProgress.maximum)% read" : nil
        return [chapter.uploadedAt?.formatted(date: .abbreviated, time: .omitted), place, chapter.scanlator].compactMap { $0 }
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(chapter.name).lineLimit(2)
                if !info.isEmpty { Text(info).font(.caption).foregroundStyle(Palette.secondaryText) }
            }
            Spacer()
            if chapter.isBookmarked { Image(systemName: "bookmark.fill").foregroundStyle(Palette.accent).accessibilityLabel("Bookmarked") }
            if chapter.isDownloaded {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(Palette.primary).accessibilityLabel("Downloaded")
            } else if isQueued {
                ProgressView().accessibilityLabel("Waiting to download")
            }
        }
        .foregroundStyle(chapter.isRead ? Palette.secondaryText.opacity(0.7) : Palette.text)
        .accessibilityElement(children: .combine)
        .accessibilityValue(chapter.isRead ? "Read" : "")
    }
}

struct StarRating: View {
    let halfStars: Int?
    let onChange: (Int?) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(1...5, id: \.self) { star in
                Image(systemName: icon(star))
                    .foregroundStyle(Palette.accent)
                    .onTapGesture { onChange(next(star)) }
            }
        }
        .font(.title3)
        .accessibilityElement()
        .accessibilityLabel("Your rating")
        .accessibilityValue(halfStars.map { "\((Double($0) / 2).formatted()) of 5 stars" } ?? "None")
        .accessibilityAdjustableAction { direction in
            let value = (halfStars ?? 0) + (direction == .increment ? 1 : -1)
            onChange(value <= 0 ? nil : min(value, 10))
        }
    }

    private func icon(_ star: Int) -> String {
        let value = halfStars ?? 0
        return value >= star * 2 ? "star.fill" : value == star * 2 - 1 ? "star.leadinghalf.filled" : "star"
    }

    /// A tap gives the whole star, another one half of it, and a third takes the rating back.
    private func next(_ star: Int) -> Int? {
        switch halfStars {
        case star * 2: star * 2 - 1
        case star * 2 - 1: nil
        default: star * 2
        }
    }
}
