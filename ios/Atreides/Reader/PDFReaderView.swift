import PDFKit
import SwiftUI

struct PDFReaderView: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var page: Int
    @State private var isDefining = false
    let item: LibraryItem

    init(item: LibraryItem) {
        self.item = item
        _page = State(initialValue: item.page)
    }

    private var pageCount: Int { max(item.pageCount ?? 1, 1) }

    var body: some View {
        NavigationStack {
            PDFPages(url: library.url(of: item), page: $page)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(item.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Close", action: { dismiss() }) }
                    ToolbarItem(placement: .primaryAction) {
                        Button { isDefining = true } label: { Image(systemName: "character.book.closed") }.accessibilityLabel("Dictionary")
                    }
                    ToolbarItem(placement: .bottomBar) { Text("Page \(page + 1) of \(pageCount)").font(.caption).monospacedDigit() }
                }
        }
        .tint(Palette.primary)
        .sheet(isPresented: $isDefining) { NavigationStack { DictionaryView() }.presentationDetents([.medium, .large]) }
        .onChange(of: page) { page in
            library.setProgress(pageCount < 2 ? TextProgress.maximum : page * TextProgress.maximum / (pageCount - 1), of: item.id)
        }
        .countsReadingTime()
    }
}

private struct PDFPages: UIViewRepresentable {
    let url: URL
    @Binding var page: Int

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.backgroundColor = UIColor(Palette.background)
        view.displayDirection = .vertical
        view.autoScales = true
        view.document = PDFDocument(url: url)
        let start = page
        DispatchQueue.main.async {
            if start > 0, let first = view.document?.page(at: start) { view.go(to: first) }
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

    func body(content: Content) -> some View {
        content
            .onAppear { since = Date() }
            .onDisappear(perform: count)
            .onChange(of: phase) { phase in
                if phase == .active { since = since ?? Date() } else { count() }
            }
    }

    private func count() {
        if let since { library.addReadingTime(Int(Date().timeIntervalSince(since))) }
        since = nil
    }
}

extension View {
    func countsReadingTime() -> some View { modifier(ReadingTime()) }
}
