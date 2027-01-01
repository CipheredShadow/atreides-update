import SwiftUI
import UniformTypeIdentifiers

/// Finds published books to read on paper.
struct PaperBooksView: View {
    @EnvironmentObject private var paper: PaperStore
    @EnvironmentObject private var library: LibraryStore
    @State private var search = ""
    @State private var asked = ""
    @State private var subject: String? = "self-help"
    @State private var items: [LibraryItem] = []
    @State private var page = 0
    @State private var hasMore = true
    @State private var isLoading = false
    @State private var problem: String?
    @State private var opened: LibraryItem?

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 14, alignment: .top)], spacing: 20) {
                ForEach(items, id: \.gridId) { item in
                    Button { library.attempt { opened = try paper.keep(item, inLibrary: false) } } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            CoverView(item: item)
                            Text(item.title).font(.subheadline.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading)
                            Text(isKept(item) ? "In library" : item.author ?? (item.url.hasPrefix("by-hand/") ? "Add it as you typed it" : ""))
                                .font(.caption).foregroundStyle(Palette.secondaryText).lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    .onAppear { if item.gridId == items.last?.gridId { Task { await loadMore() } } }
                }
            }
            if isLoading { ProgressView().padding(40) }
            if let problem {
                Text(problem).multilineTextAlignment(.center).padding()
                Button("Try again") { Task { await loadMore() } }.buttonStyle(PrimaryButton())
            }
        }
        .contentMargin()
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle("Paper books")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "Title, author or ISBN")
        .onSubmit(of: .search) { asked = search }
        .onChange(of: search) { if $0.isEmpty { asked = "" } }
        .task(id: "\(asked)|\(subject ?? "")") { await restart() }
        .navigationDestination(isPresented: Binding(get: { opened != nil }, set: { if !$0 { opened = nil } })) { if let opened { TitleView(opened) } }
        .toolbar {
            Menu {
                Picker("Subject", selection: $subject) {
                    Text("All").tag(String?.none)
                    ForEach(OpenLibrary.subjects, id: \.1) { Text($0.0).tag(Optional($0.1)) }
                }
            } label: { Image(systemName: "line.3.horizontal.decrease.circle") }
                .accessibilityLabel("Subject")
        }
    }

    private func isKept(_ item: LibraryItem) -> Bool { library.items.contains { $0.gridId == item.gridId } }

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
        let text = asked
        do {
            // A search looks through everything
            let found = try await paper.catalogue.search(text, subject: text.isBlank ? subject ?? "self-help" : nil, page: page + 1)
            guard !Task.isCancelled, text == asked else { return }
            page += 1
            hasMore = found.numFound > page * OpenLibrary.pageSize
            let known = Set(items.map(\.url))
            items += found.docs.map(\.item).filter { !known.contains($0.url) }
            // For a book the catalogue doesn't have
            if !hasMore, !text.isBlank { items.append(PaperStore.byHand(text.trimmingCharacters(in: .whitespaces))) }
        } catch {
            guard !Task.isCancelled else { return }
            problem = error.localizedDescription
        }
        isLoading = false
    }
}

/// Times the reading of a paper book, and asks which page it stopped at.
struct PaperReadingView: View {
    private enum Dialog: String, Identifiable {
        case finish, pages, quote
        var id: String { rawValue }
    }

    @EnvironmentObject private var paper: PaperStore
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var dialog: Dialog?
    @State private var isDiscarding = false
    let opened: OpenChapter

    private var item: LibraryItem { library.item(opened.item.id) ?? opened.item }
    private var session: PaperSession? { paper.session.flatMap { $0.itemId == item.id ? $0 : nil } }
    private var startPage: Int { item.isFinished ? 0 : item.pageCount.map { PaperPages.page(at: item.lastPlace, count: $0) } ?? 0 }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    CoverView(item: item).frame(width: 150)
                    Text(item.title).font(.sectionTitle).multilineTextAlignment(.center)
                    if let author = item.author { Text(author).foregroundStyle(Palette.secondaryText) }
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        let seconds = Int(session?.elapsed() ?? 0)
                        Text(seconds >= 3600 ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60) : String(format: "%02d:%02d", seconds / 60, seconds % 60))
                            .font(.system(size: 56, weight: .light)).monospacedDigit()
                    }
                    Text(item.pageCount.map { startPage == 0 ? "\($0) pages" : "Page \(startPage) of \($0)" } ?? "Set how many pages it has to keep your place").foregroundStyle(Palette.secondaryText)
                    HStack {
                        Button(session == nil ? "Start" : session?.runningSince == nil ? "Resume" : "Pause") { paper.toggleTimer(item) }.buttonStyle(PrimaryButton())
                        Button(session == nil ? "Log reading" : "Finish") { dialog = .finish }.buttonStyle(.bordered).controlSize(.large)
                    }
                    Button("Add a quote", systemImage: "text.quote") { dialog = .quote }
                }
                .padding()
                .frame(maxWidth: .infinity)
            }
            .background(Palette.background.ignoresSafeArea())
            .foregroundStyle(Palette.text)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { dialog = .pages } label: { Image(systemName: "number") }.accessibilityLabel("Set the number of pages")
                    if session != nil { Button { isDiscarding = true } label: { Image(systemName: "trash") }.accessibilityLabel("Discard this session") }
                }
            }
            .confirmationDialog("Discard the time of this session?", isPresented: $isDiscarding, titleVisibility: .visible) {
                Button("Discard", role: .destructive, action: paper.discard)
            }
        }
        .tint(Palette.primary)
        .sheet(item: $dialog) { dialog in
            switch dialog {
            case .finish: FinishForm(item: item, startPage: startPage, minutes: Int((session?.elapsed() ?? 0) / 60 + 0.5)) { dismiss() }
            case .pages: PagesForm(item: item)
            case .quote: QuoteForm(item: item, chapter: opened.chapter, startPage: startPage)
            }
        }
    }
}

private struct FinishForm: View {
    @EnvironmentObject private var paper: PaperStore
    @Environment(\.dismiss) private var dismiss
    @State private var page = ""
    @State private var time = ""
    let item: LibraryItem
    let startPage: Int
    let minutes: Int
    let onDone: () -> Void

    private var isValid: Bool {
        guard (Int(time.isEmpty ? "0" : time) ?? 9999) <= 1440 else { return false }
        return item.pageCount == nil || Int(page).map { (0...item.pageCount!).contains($0) } == true
    }

    var body: some View {
        NavigationStack {
            Form {
                if let count = item.pageCount {
                    LabeledContent("Page (up to \(count))") { TextField("Page", text: $page).keyboardType(.numberPad).multilineTextAlignment(.trailing) }
                }
                LabeledContent("Minutes") { TextField("Minutes", text: $time).keyboardType(.numberPad).multilineTextAlignment(.trailing) }
                if let count = item.pageCount { Button("I finished the book") { save(count) } }
            }
            .navigationTitle("Where did you stop?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save(Int(page)) }.disabled(!isValid) }
            }
        }
        .presentationDetents([.medium])
        .onAppear {
            page = startPage > 0 ? "\(startPage)" : ""
            time = minutes > 0 ? "\(minutes)" : ""
        }
    }

    private func save(_ page: Int?) {
        paper.finish(item, page: page, minutes: min(Int(time) ?? 0, 1440))
        dismiss()
        onDone()
    }
}

private struct PagesForm: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var pages = ""
    let item: LibraryItem

    private var number: Int? { Int(pages).flatMap { (1...30000).contains($0) ? $0 : nil } }

    var body: some View {
        NavigationStack {
            Form { TextField("Pages", text: $pages).keyboardType(.numberPad) }
                .navigationTitle("Number of pages")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    Button("Save") {
                        library.update(item.id) { $0.pageCount = number }
                        dismiss()
                    }
                    .disabled(number == nil)
                }
        }
        .presentationDetents([.medium])
        .onAppear { pages = item.pageCount.map(String.init) ?? "" }
    }
}

private struct QuoteForm: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var quote = ""
    @State private var note = ""
    @State private var page = ""
    let item: LibraryItem
    let chapter: Chapter
    let startPage: Int

    var body: some View {
        NavigationStack {
            Form {
                TextField("Quote", text: $quote, axis: .vertical).lineLimit(3...8)
                TextField("Note", text: $note, axis: .vertical).lineLimit(1...4)
                TextField("Page", text: $page).keyboardType(.numberPad)
            }
            .navigationTitle("Add a quote")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(quote.isBlank) }
            }
        }
        .onAppear { page = startPage > 0 ? "\(startPage)" : "" }
    }

    private func save() {
        let number = Int(page)
        let progress = item.pageCount.flatMap { count in number.map { PaperPages.progress(of: $0, count: count) } } ?? item.lastPlace
        _ = library.save(Highlight(
            itemId: item.id, chapterId: chapter.id, progress: progress, quote: quote.trimmingCharacters(in: .whitespacesAndNewlines),
            note: note.trimmingCharacters(in: .whitespacesAndNewlines), place: number.map { "Page \($0)" } ?? ""
        ))
        dismiss()
    }
}

/// Adds the books of a list from Goodreads or StoryGraph.
struct ImportListView: View {
    @EnvironmentObject private var paper: PaperStore
    @State private var isChoosing = false

    var body: some View {
        Section {
            switch paper.importing {
            case let .running(done, total): ProgressView("Adding \(done) of \(total) books", value: Double(done), total: Double(max(total, 1)))
            case let .done(added, skipped): Text("Books added: \(added). Already there: \(skipped).")
            case let .failed(reason): Text(reason)
            case .no: EmptyView()
            }
            Button("Import from Goodreads or StoryGraph") { isChoosing = true }
        } header: {
            Text("Paper books")
        } footer: {
            Text("Export your list on their website first, then choose the CSV file here.")
        }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.commaSeparatedText, .plainText]) { if case let .success(file) = $0 { Task { await paper.importList(file) } } }
    }
}
