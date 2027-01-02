import SwiftUI

/// How pages follow each other, with the numbers Android keeps them by.
enum MangaMode: Int, CaseIterable {
    case leftToRight = 1, rightToLeft = 2, strip = 4

    var name: String {
        switch self {
        case .leftToRight: "Left to right"
        case .rightToLeft: "Right to left"
        case .strip: "Long strip"
        }
    }

    private static let mask = 0x7

    init?(flags: Int) {
        switch flags & Self.mask {
        case 1: self = .leftToRight
        case 2: self = .rightToLeft
        case 3, 4, 5: self = .strip
        default: return nil
        }
    }

    func applied(to flags: Int) -> Int { flags & ~Self.mask | rawValue }
}

@MainActor
final class MangaReaderModel: ObservableObject {
    @Published private(set) var chapter: Chapter
    @Published private(set) var file: MangaFile?
    @Published private(set) var ratios: [CGFloat] = []
    @Published private(set) var problem: String?
    @Published var page = 0 { didSet { if page != oldValue { keep() } } }

    let item: LibraryItem
    let chapters: [Chapter]
    private let library: LibraryStore
    private let images = NSCache<NSString, UIImage>()
    private var readingSince: Date?

    /// - Parameter page: where to start, or nil for where the chapter was left.
    init(_ opened: OpenChapter, library: LibraryStore, page: Int?) {
        item = opened.item
        chapter = opened.chapter
        chapters = library.chapters(of: opened.item).reversed()
        self.library = library
        images.countLimit = 12
        Task { await open(opened.chapter, page: page) }
    }

    private var index: Int? { chapters.firstIndex { $0.id == chapter.id } }
    var next: Chapter? { index.flatMap { chapters.indices.contains($0 + 1) ? chapters[$0 + 1] : nil } }
    var previous: Chapter? { index.flatMap { $0 > 0 ? chapters[$0 - 1] : nil } }
    var count: Int { file?.count ?? 0 }

    private func open(_ chapter: Chapter, page: Int? = nil) async {
        file = nil
        problem = nil
        self.chapter = chapter
        let url = library.folder.appendingPathComponent("Manga/\(chapter.url)")
        do {
            let (file, ratios) = try await Task.detached {
                let file = try MangaFile(url: url)
                return (file, file.ratios())
            }.value
            self.ratios = ratios
            self.page = min(max(page ?? (chapter.isRead ? 0 : chapter.lastPlace), 0), file.count - 1)
            self.file = file
            keep()
        } catch {
            problem = error.localizedDescription
        }
    }

    func move(to chapter: Chapter) {
        countTime()
        let current = (try? library.database.chapter(chapter.id)) ?? chapter
        library.addReadingStart(current)
        startTime()
        Task { await open(current) }
    }

    private func keep() { if let file { library.setPlace(page, isRead: page == file.count - 1, of: chapter) } }

    func image(_ page: Int) async -> UIImage? {
        guard let file else { return nil }
        let key = "\(chapter.id)/\(page)" as NSString
        if let image = images.object(forKey: key) { return image }
        let width = UIScreen.main.nativeBounds.width * 1.5
        let image = await Task.detached { file.image(page, width: width) }.value
        if let image { images.setObject(image, forKey: key) }
        return image
    }

    func startTime() { readingSince = readingSince ?? Date() }

    func countTime() {
        if let readingSince { library.addReadingTime(Int(Date().timeIntervalSince(readingSince)), of: chapter) }
        readingSince = nil
    }
}

struct MangaReaderView: View {
    private enum Sheet: Identifiable {
        case chapters, comments(Int?), compose(CirclePage.Anchor)
        var id: String {
            switch self {
            case .chapters: "chapters"
            case let .comments(page): "comments \(page ?? -1)"
            case let .compose(anchor): "compose \(anchor.place)"
            }
        }
    }

    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var circle: CircleStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var model: MangaReaderModel
    @AppStorage("manga_page_number") private var showsPageNumber = true
    @AppStorage("manga_mode") private var usual = MangaMode.rightToLeft
    @AppStorage("manga_seconds") private var seconds = 8
    @State private var isTurning = false
    @State private var mode: MangaMode?
    @State private var showsMenu = true
    @State private var sheet: Sheet?
    private let opened: OpenChapter

    init(_ opened: OpenChapter, library: LibraryStore, page: Int?) {
        self.opened = opened
        _mode = State(initialValue: MangaMode(flags: opened.item.readerFlags))
        _model = StateObject(wrappedValue: MangaReaderModel(opened, library: library, page: page))
    }

    private var shownMode: MangaMode { mode ?? usual }
    private var title: CirclePage.Title { .init(model.item) }
    private var progress: CircleProgress { circle.progress(of: title) }

    private func threads(on page: Int?) -> [Circle.Thread] {
        guard opened.isInCircle else { return [] }
        let progress = progress
        return (circle.circle?.threads(of: title.key) ?? []).filter { thread in
            guard let anchor = thread.anchor, progress.chapters(at: anchor).contains(where: { $0.id == model.chapter.id }) else { return false }
            return page == nil || anchor.page == nil || anchor.page?.index == page
        }
    }

    private func pinned(on page: Int) -> [Circle.Thread] { threads(on: page).filter { !$0.isResolved && $0.anchor?.page?.x != nil } }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let problem = model.problem {
                    Text(problem).foregroundStyle(.white).padding()
                } else if model.file == nil {
                    ProgressView().tint(.white)
                } else if shownMode == .strip {
                    strip.id(model.chapter.id)
                } else {
                    pages.id("\(model.chapter.id) \(shownMode)")
                }
            }
            .overlay(alignment: .bottom) {
                if showsPageNumber, !showsMenu, model.count > 0 {
                    Text("\(model.page + 1)/\(model.count)").font(.caption).monospacedDigit().foregroundStyle(.white).shadow(color: .black, radius: 2).padding(.bottom, 4)
                }
            }
            .navigationTitle(model.chapter.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { buttons }
            .toolbar(showsMenu ? .visible : .hidden, for: .navigationBar, .bottomBar)
            .toolbarBackground(.visible, for: .navigationBar, .bottomBar)
            .statusBarHidden(!showsMenu)
        }
        .tint(Palette.primary)
        .preferredColorScheme(.dark)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .chapters: chapters
            case let .comments(page):
                CircleThreadList(threads: threads(on: page), progress: progress, areHere: page != nil, add: [
                    ("Comment on this page", { compose(.init(index: model.page)) }), ("Comment on this chapter", { compose(nil) }),
                ])
            case let .compose(anchor): CircleCommentEditor(title: title, anchor: anchor)
            }
        }
        .task(id: isTurning ? model.page + 1 : 0) {
            guard isTurning, (try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)) != nil else { return }
            if model.page < model.count - 1 { withAnimation { model.page += 1 } } else { isTurning = false }
        }
        .onAppear(perform: model.startTime)
        .onDisappear(perform: model.countTime)
        .onChange(of: phase) { $0 == .active ? model.startTime() : model.countTime() }
    }

    private func compose(_ spot: CirclePage.Anchor.PageSpot?) {
        sheet = .compose(.init(chapterName: model.chapter.name, chapterNumber: model.chapter.number ?? -1, progress: spot?.index ?? 0, page: spot))
    }

    private func page(_ index: Int, zooms: Bool) -> some View {
        LoadedPage(model: model, index: index) { image in
            MangaPage(
                image: image, name: "Page \(index + 1)", spots: pinned(on: index).compactMap { $0.anchor?.page }.map { CGPoint(x: $0.x ?? 0, y: $0.y ?? 0) },
                zooms: zooms, onTap: zooms ? turn : { _ in
                    isTurning = false
                    withAnimation { showsMenu.toggle() }
                }, onPin: { _ in sheet = .comments(index) },
                onHold: opened.isInCircle ? { compose(.init(index: index, x: $0.x, y: $0.y)) } : nil
            )
        }
    }

    /// The outer parts of the screen turn the page.
    private func turn(_ point: CGPoint) {
        isTurning = false
        let part = point.x / UIScreen.main.bounds.width
        guard !showsMenu, part < 0.3 || part > 0.7 else { return withAnimation { showsMenu.toggle() } }
        let isForward = (part > 0.7) == (shownMode == .leftToRight)
        if isForward, model.page == model.count - 1 { return model.next.map(model.move) ?? { showsMenu = true }() }
        if !isForward, model.page == 0 { return model.previous.map(model.move) ?? { showsMenu = true }() }
        withAnimation { model.page += isForward ? 1 : -1 }
    }

    private var pages: some View {
        TabView(selection: $model.page) {
            ForEach(0..<model.count, id: \.self) { index in
                page(index, zooms: true).ignoresSafeArea().tag(index).environment(\.layoutDirection, .leftToRight)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .environment(\.layoutDirection, shownMode == .rightToLeft ? .rightToLeft : .leftToRight)
        .ignoresSafeArea()
    }

    private var strip: some View {
        GeometryReader { screen in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(0..<model.count, id: \.self) { index in
                            page(index, zooms: false)
                                .frame(width: min(screen.size.width, 800), height: min(screen.size.width, 800) * model.ratios[index])
                                .background(GeometryReader { page in
                                    let frame = page.frame(in: .named("strip"))
                                    Color.clear.preference(key: ShownPage.self, value: frame.minY <= screen.size.height / 2 && frame.maxY > screen.size.height / 2 ? index : nil)
                                })
                                .id(index)
                        }
                        Button(model.next == nil ? "Close" : "Next chapter") { if let next = model.next { model.move(to: next) } else { dismiss() } }
                            .buttonStyle(PrimaryButton()).padding(40)
                            .onAppear { model.page = model.count - 1 }
                    }
                }
                .coordinateSpace(name: "strip")
                .onPreferenceChange(ShownPage.self) { if let page = $0, page != model.page, !isTurning { model.page = page } }
                .onAppear { proxy.scrollTo(model.page, anchor: .top) }
                .onChange(of: model.page) { page in if isTurning { withAnimation(.easeInOut(duration: 1)) { proxy.scrollTo(page, anchor: .top) } } }
            }
        }
        .ignoresSafeArea()
    }

    @ToolbarContentBuilder
    private var buttons: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
        ToolbarItemGroup(placement: .primaryAction) {
            if opened.isInCircle { Button { sheet = .comments(model.page) } label: { Image(systemName: "text.bubble") }.accessibilityLabel("Comments") }
            Menu {
                Button(isTurning ? "Stop turning pages" : "Turn pages on their own", systemImage: isTurning ? "pause" : "play") {
                    isTurning.toggle()
                    showsMenu = !isTurning
                }
                Picker("Seconds for a page", selection: $seconds) { ForEach([3, 5, 8, 12, 20, 30], id: \.self) { Text("\($0) seconds a page") } }.pickerStyle(.menu)
                Picker("Reading mode", selection: Binding(get: { shownMode }, set: { chosen in
                    mode = chosen
                    library.update(model.item.id) { $0.readerFlags = chosen.applied(to: $0.readerFlags) }
                })) { ForEach(MangaMode.allCases, id: \.self) { Text($0.name) } }
            } label: { Image(systemName: "rectangle.portrait.on.rectangle.portrait") }
                .accessibilityLabel("Reading mode")
        }
        ToolbarItemGroup(placement: .bottomBar) {
            Button { sheet = .chapters } label: { Image(systemName: "list.bullet") }.accessibilityLabel("Chapters")
            Spacer()
            Button { model.previous.map(model.move) } label: { Image(systemName: "chevron.left") }.disabled(model.previous == nil).accessibilityLabel("Previous chapter")
            Text("\(model.page + 1) of \(max(model.count, 1))").font(.caption).monospacedDigit()
            Button { model.next.map(model.move) } label: { Image(systemName: "chevron.right") }.disabled(model.next == nil).accessibilityLabel("Next chapter")
            Spacer()
        }
    }

    private var chapters: some View {
        NavigationStack {
            List(model.chapters) { chapter in
                Button {
                    model.move(to: chapter)
                    sheet = nil
                } label: { Text(chapter.name).fontWeight(chapter.id == model.chapter.id ? .semibold : .regular) }
            }
            .navigationTitle("Chapters")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct ShownPage: PreferenceKey {
    static let defaultValue: Int? = nil
    static func reduce(value: inout Int?, nextValue: () -> Int?) { value = value ?? nextValue() }
}

private struct LoadedPage<Content: View>: View {
    @ObservedObject var model: MangaReaderModel
    let index: Int
    @ViewBuilder let content: (UIImage?) -> Content
    @State private var image: UIImage?

    var body: some View {
        content(image)
            .overlay { if image == nil { ProgressView().tint(.white) } }
            .task { image = await model.image(index) }
    }
}
