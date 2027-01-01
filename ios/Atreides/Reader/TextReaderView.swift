import SwiftUI

struct TextReaderView: View {
    private enum Sheet: String, Identifiable {
        case contents, settings, comments, search
        var id: String { rawValue }
    }

    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var model: TextReaderModel
    @State private var sheet: Sheet?
    @AppStorage("readerTheme") private var theme = ReaderStyle.Theme.paper
    @AppStorage("readerSize") private var size = 19.0
    @AppStorage("readerSpacing") private var spacing = 1.6
    @AppStorage("readerMargin") private var margin = 20.0
    @AppStorage("readerBookFont") private var usesBookFont = true
    @AppStorage("readerJustified") private var isJustified = false
    @AppStorage("scroll_speed") private var scrollSpeed = 30.0
    @AppStorage("speech_rate") private var rate = 1.0

    private var style: ReaderStyle { .init(theme: theme, size: size, spacing: spacing, margin: margin, usesBookFont: usesBookFont, isJustified: isJustified) }

    init(_ opened: OpenChapter, library: LibraryStore, circle: CircleStore, load: @escaping TextReaderModel.Loader) {
        let saved = UserDefaults.standard
        let style = ReaderStyle(
            theme: saved.string(forKey: "readerTheme").flatMap(ReaderStyle.Theme.init) ?? .paper,
            size: saved.object(forKey: "readerSize") as? Double ?? 19,
            spacing: saved.object(forKey: "readerSpacing") as? Double ?? 1.6,
            margin: saved.object(forKey: "readerMargin") as? Double ?? 20,
            usesBookFont: saved.object(forKey: "readerBookFont") as? Bool ?? true,
            isJustified: saved.bool(forKey: "readerJustified")
        )
        _model = StateObject(wrappedValue: TextReaderModel(opened, library: library, circle: circle, style: style, load: load))
    }

    var body: some View {
        NavigationStack {
            WebPage(view: model.webView)
                .ignoresSafeArea(edges: .bottom)
                .background(Color(UIColor(rgb: theme.colors.background)).ignoresSafeArea())
                .overlay { status }
                .overlay(alignment: .bottom) { if model.wayBack != nil { wayBack } }
                .navigationTitle(model.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { buttons }
                .toolbar(model.showsMenu ? .visible : .hidden, for: .navigationBar, .bottomBar)
                .toolbarBackground(Color(UIColor(rgb: theme.colors.background)), for: .navigationBar, .bottomBar)
                .toolbarBackground(.visible, for: .navigationBar, .bottomBar)
                .statusBarHidden(!model.showsMenu)
        }
        .tint(Palette.primary)
        .preferredColorScheme(theme.isDark ? .dark : .light)
        .onChange(of: style, perform: model.apply)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .contents: contents
            case .search: TextSearchView(model: model)
            case .settings: settings.presentationDetents([.medium])
            case .comments:
                CircleThreadList(threads: model.threads, progress: model.circleProgress, add: [("Comment on this chapter", {
                    self.sheet = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { model.composeOnChapter() }
                })])
            }
        }
        .sheet(isPresented: Binding(get: { model.definition != nil }, set: { if !$0 { model.definition = nil } })) {
            NavigationStack { DictionaryView(word: WordForms.term(in: model.definition ?? "")) }.presentationDetents([.medium, .large])
        }
        .sheet(isPresented: Binding(get: { model.thread != nil }, set: { if !$0 { model.thread = nil } }), onDismiss: model.paintHighlights) {
            CircleThreadList(threads: model.threads.filter { $0.id == model.thread }, progress: model.circleProgress, areHere: true, add: [])
        }
        .sheet(isPresented: Binding(get: { model.composing != nil }, set: { if !$0 { model.composing = nil } }), onDismiss: model.paintHighlights) {
            CircleCommentEditor(title: model.circleTitle, anchor: model.composing)
        }
        .sheet(item: $model.editing, onDismiss: model.paintHighlights) { HighlightEditor(highlight: $0) }
        .onAppear(perform: model.startTime)
        .onDisappear {
            model.stopSpeaking()
            model.countTime()
        }
        .onChange(of: phase) { phase in phase == .active ? model.startTime() : model.countTime() }
    }

    private var wayBack: some View {
        HStack(spacing: 16) {
            Button("Back to \(model.wayBackPercent)%", action: model.goBack).fontWeight(.semibold)
            Button("Stay here", action: model.stayHere)
        }
        .padding(.horizontal, 20)
        .frame(minHeight: 44)
        .background(.regularMaterial, in: Capsule())
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private var status: some View {
        if let problem = model.problem {
            VStack(spacing: 16) {
                Text(problem).multilineTextAlignment(.center)
                Button("Try again", action: model.retry).buttonStyle(PrimaryButton())
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.background)
        } else if model.isLoading {
            ProgressView()
        }
    }

    @ToolbarContentBuilder
    private var buttons: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
        ToolbarItemGroup(placement: .primaryAction) {
            if model.isInCircle { Button { sheet = .comments } label: { Image(systemName: "text.bubble") }.accessibilityLabel("Comments") }
            Button(action: model.toggleSpeaking) { Image(systemName: model.isSpeaking ? "stop.circle" : "speaker.wave.2") }
                .accessibilityLabel(model.isSpeaking ? "Stop reading aloud" : "Read aloud")
            Button(action: model.toggleScrolling) { Image(systemName: model.isScrolling ? "pause" : "arrow.down.to.line") }
                .accessibilityLabel(model.isScrolling ? "Stop auto scroll" : "Start auto scroll")
            Button { sheet = .settings } label: { Image(systemName: "textformat.size") }.accessibilityLabel("Text settings")
        }
        ToolbarItemGroup(placement: .bottomBar) {
            Button { sheet = .contents } label: { Image(systemName: "list.bullet") }.accessibilityLabel("Contents")
            Spacer()
            Button(action: model.moveBack) { Image(systemName: "chevron.left") }
                .disabled(!model.hasPrevious).accessibilityLabel("Previous chapter")
            VStack {
                Text("\(model.total * 100 / TextProgress.maximum)% read").monospacedDigit()
                if model.minutesLeft > 0 { Text("\(model.minutesLeft) min left") }
            }
            .font(.caption)
            Button(action: model.moveForward) { Image(systemName: "chevron.right") }
                .disabled(!model.hasNext).accessibilityLabel("Next chapter")
            Spacer()
            Button { sheet = .search } label: { Image(systemName: "magnifyingglass") }.accessibilityLabel("Search the text")
            Button { model.definition = "" } label: { Image(systemName: "character.book.closed") }.accessibilityLabel("Dictionary")
        }
    }

    @ViewBuilder
    private var contents: some View {
        if model.item.type == .book || model.chapters.count < 2 { sections } else { chapters }
    }

    private var chapters: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List(model.chapters) { chapter in
                    Button {
                        model.openOther(chapter)
                        sheet = nil
                    } label: {
                        Text(chapter.name).fontWeight(chapter.id == model.chapter.id ? .semibold : .regular)
                            .foregroundStyle(chapter.id == model.chapter.id ? Palette.primary : Palette.text)
                    }
                    .id(chapter.id)
                }
                .onAppear { proxy.scrollTo(model.chapter.id, anchor: .center) }
            }
            .navigationTitle("Chapters")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var sections: some View {
        let entries = TextContents.entries(of: model.names)
        let current = entries.last { $0.section <= model.place.section }?.section
        return NavigationStack {
            ScrollViewReader { proxy in
                List(entries, id: \.section) { entry in
                    Button {
                        model.jump(to: .init(section: entry.section, fraction: 0))
                        sheet = nil
                    } label: {
                        Text(entry.name).fontWeight(entry.section == current ? .semibold : .regular)
                            .foregroundStyle(entry.section == current ? Palette.primary : Palette.text)
                    }
                    .id(entry.section)
                }
                .onAppear { proxy.scrollTo(current, anchor: .center) }
            }
            .navigationTitle("Contents")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var settings: some View {
        Form {
            HStack {
                ForEach(ReaderStyle.Theme.allCases, id: \.self) { option in
                    Button { theme = option } label: {
                        SwiftUI.Circle().fill(Color(UIColor(rgb: option.colors.background)))
                            .overlay(Text("A").foregroundStyle(Color(UIColor(rgb: option.colors.text))))
                            .overlay(SwiftUI.Circle().stroke(option == theme ? Palette.primary : Palette.outline, lineWidth: option == theme ? 3 : 1))
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(option.rawValue)
                    .frame(maxWidth: .infinity)
                }
            }
            Stepper("Text size: \(Int(size))", value: $size, in: 12...36)
            Stepper("Line spacing: \(spacing.formatted())", value: $spacing, in: 1...2.4, step: 0.1)
            Stepper("Margins: \(Int(margin))", value: $margin, in: 4...60, step: 4)
            SpeechRatePicker(rate: $rate)
            Stepper("Auto scroll speed: \(Int(scrollSpeed / 10))", value: $scrollSpeed, in: 10...120, step: 10)
            Toggle("Book font", isOn: $usesBookFont)
            Toggle("Justified text", isOn: $isJustified)
        }
    }
}

private struct WebPage: UIViewRepresentable {
    let view: ReaderWebView
    func makeUIView(context _: Context) -> ReaderWebView { view }
    func updateUIView(_: ReaderWebView, context _: Context) {}
}

private struct HighlightEditor: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State var highlight: Highlight

    var body: some View {
        NavigationStack {
            Form {
                Text(highlight.quote).font(.custom(BookFont.regular, size: 16, relativeTo: .body)).lineLimit(6)
                TextField("Note", text: $highlight.note, axis: .vertical).lineLimit(3...8)
                Picker("Color", selection: $highlight.tint) {
                    ForEach(Highlight.Tint.allCases, id: \.self) { Text($0.name) }
                }
                Button("Delete highlight", role: .destructive) {
                    library.remove(highlight)
                    dismiss()
                }
            }
            .navigationTitle("Highlight")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("Save") {
                    _ = library.save(highlight)
                    dismiss()
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
