import PDFKit
import SwiftUI

struct PDFReaderView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var circle: CircleStore
    @State private var showsComments = false
    @State private var composing: CirclePage.Anchor?
    @Environment(\.dismiss) private var dismiss
    @State private var document: PDFDocument?
    @State private var page = 0
    @State private var problem: String?
    @State private var isDefining = false
    let opened: OpenChapter
    let getFile: () async throws -> URL

    private var pageCount: Int { max(document?.pageCount ?? 1, 1) }

    var body: some View {
        NavigationStack {
            Group {
                if let document {
                    PDFPages(document: document, page: $page).ignoresSafeArea(edges: .bottom)
                } else if let problem {
                    Text(problem).padding()
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.background)
            .navigationTitle(opened.item.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Palette.background, for: .navigationBar, .bottomBar)
            .toolbarBackground(.visible, for: .navigationBar, .bottomBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", action: { dismiss() }) }
                ToolbarItemGroup(placement: .primaryAction) {
                    if opened.isInCircle {
                        Button { showsComments = true } label: { Image(systemName: threads.isEmpty ? "text.bubble" : "text.bubble.fill") }.accessibilityLabel("Comments on this page")
                    }
                    Button { isDefining = true } label: { Image(systemName: "character.book.closed") }.accessibilityLabel("Dictionary")
                }
                ToolbarItem(placement: .bottomBar) { Text("Page \(page + 1) of \(pageCount)").font(.caption).monospacedDigit() }
            }
        }
        .tint(Palette.primary)
        .sheet(isPresented: $isDefining) { NavigationStack { DictionaryView() }.presentationDetents([.medium, .large]) }
        .sheet(isPresented: $showsComments) {
            CircleThreadList(threads: threads, progress: circle.progress(of: title), areHere: true, add: [("Comment on this page", {
                showsComments = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    composing = .init(
                        chapterName: opened.chapter.name, chapterNumber: opened.chapter.number ?? -1,
                        progress: PageProgress.progress(of: page, count: pageCount), page: .init(index: page)
                    )
                }
            })])
        }
        .sheet(isPresented: Binding(get: { composing != nil }, set: { if !$0 { composing = nil } })) { CircleCommentEditor(title: title, anchor: composing) }
        .task { await open() }
        .onChange(of: page) { page in
            let progress = PageProgress.progress(of: page, count: pageCount)
            library.setPlace(progress, isRead: progress >= TextProgress.maximum, of: opened.chapter)
        }
        .countsReadingTime(of: opened.chapter)
    }

    private var title: CirclePage.Title { .init(opened.item) }

    private var threads: [Circle.Thread] {
        guard opened.isInCircle else { return [] }
        return (circle.circle?.threads(of: title.key) ?? []).filter { $0.anchor?.page?.index == page }
    }

    private func open() async {
        guard document == nil else { return }
        do {
            let file = try await getFile()
            guard let found = PDFDocument(url: file), !found.isLocked else {
                throw BookFile.Unreadable(errorDescription: "This PDF is damaged or locked with a password.")
            }
            let isReread = opened.chapter.isRead && opened.chapter.lastPlace >= TextProgress.maximum
            let goal = circle.circle?.threads.first { $0.id == opened.thread }?.anchor?.page?.index
            page = goal.map { min($0, found.pageCount - 1) } ?? (isReread ? 0 : PageProgress.page(at: opened.chapter.lastPlace, count: found.pageCount))
            document = found
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// Pages as progress through a book, which is out of `TextProgress.maximum`.
enum PageProgress {
    static func progress(of page: Int, count: Int) -> Int {
        guard count > 1 else { return TextProgress.maximum }
        // Rounded up, so that it gives the same page back
        return (min(max(page, 0), count - 1) * TextProgress.maximum + count - 2) / (count - 1)
    }

    static func page(at progress: Int, count: Int) -> Int { min(max(progress, 0), TextProgress.maximum) * max(count - 1, 0) / TextProgress.maximum }
}

private struct PDFPages: UIViewRepresentable {
    let document: PDFDocument
    @Binding var page: Int

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.backgroundColor = UIColor(Palette.background)
        view.displayDirection = .vertical
        view.autoScales = true
        view.document = document
        let start = page
        DispatchQueue.main.async {
            if start > 0, let first = document.page(at: start) { view.go(to: first) }
            context.coordinator.observe(view)
        }
        return view
    }

    func updateUIView(_: PDFView, context _: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(page: $page) }

    final class Coordinator: NSObject {
        private let page: Binding<Int>

        init(page: Binding<Int>) { self.page = page }

        func observe(_ view: PDFView) {
            NotificationCenter.default.addObserver(self, selector: #selector(changed), name: .PDFViewPageChanged, object: view)
        }

        @objc private func changed(_ notification: Notification) {
            guard let view = notification.object as? PDFView, let shown = view.currentPage, let document = view.document else { return }
            page.wrappedValue = document.index(for: shown)
        }
    }
}

/// Adds the time a reader is on screen to what was read today.
private struct ReadingTime: ViewModifier {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.scenePhase) private var phase
    @State private var since: Date?
    let chapter: Chapter

    func body(content: Content) -> some View {
        content
            .onAppear { since = Date() }
            .onDisappear(perform: count)
            .onChange(of: phase) { phase in
                if phase == .active { since = since ?? Date() } else { count() }
            }
    }

    private func count() {
        if let since { library.addReadingTime(Int(Date().timeIntervalSince(since)), of: chapter) }
        since = nil
    }
}

extension View {
    func countsReadingTime(of chapter: Chapter) -> some View { modifier(ReadingTime(chapter: chapter)) }
}
