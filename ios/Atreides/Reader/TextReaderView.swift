import SwiftUI

struct TextReaderView: View {
    private enum Sheet: String, Identifiable {
        case contents, settings
        var id: String { rawValue }
    }

    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: TextReaderModel
    @State private var sheet: Sheet?
    @AppStorage("readerTheme") private var theme = ReaderStyle.Theme.paper
    @AppStorage("readerSize") private var size = 19.0
    @AppStorage("readerSpacing") private var spacing = 1.6
    @AppStorage("readerMargin") private var margin = 20.0
    @AppStorage("readerBookFont") private var usesBookFont = true

    private var style: ReaderStyle { .init(theme: theme, size: size, spacing: spacing, margin: margin, usesBookFont: usesBookFont) }

    init(item: LibraryItem, library: LibraryStore) {
        let saved = UserDefaults.standard
        let style = ReaderStyle(
            theme: saved.string(forKey: "readerTheme").flatMap(ReaderStyle.Theme.init) ?? .paper,
            size: saved.object(forKey: "readerSize") as? Double ?? 19,
            spacing: saved.object(forKey: "readerSpacing") as? Double ?? 1.6,
            margin: saved.object(forKey: "readerMargin") as? Double ?? 20,
            usesBookFont: saved.object(forKey: "readerBookFont") as? Bool ?? true
        )
        _model = StateObject(wrappedValue: TextReaderModel(item: item, library: library, style: style))
    }

    var body: some View {
        NavigationStack {
            WebPage(view: model.webView)
                .ignoresSafeArea(edges: .bottom)
                .background(Color(UIColor(rgb: theme.colors.background)).ignoresSafeArea())
                .overlay { if let problem = model.problem { Text(problem).padding() } }
                .navigationTitle(model.names.indices.contains(model.place.section) ? model.names[model.place.section] : model.item.title)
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
            case .settings: settings.presentationDetents([.medium])
            }
        }
        .sheet(isPresented: Binding(get: { model.definition != nil }, set: { if !$0 { model.definition = nil } })) {
            NavigationStack { DictionaryView(word: WordForms.term(in: model.definition ?? "")) }.presentationDetents([.medium, .large])
        }
        .sheet(item: $model.editing, onDismiss: model.paintHighlights) { HighlightEditor(highlight: $0) }
        .onDisappear(perform: model.stopSpeaking)
        .countsReadingTime()
    }

    @ToolbarContentBuilder
    private var buttons: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
        ToolbarItemGroup(placement: .primaryAction) {
            Button(action: model.toggleSpeaking) { Image(systemName: model.isSpeaking ? "stop.circle" : "speaker.wave.2") }
                .accessibilityLabel(model.isSpeaking ? "Stop reading aloud" : "Read aloud")
            Button { sheet = .settings } label: { Image(systemName: "textformat.size") }.accessibilityLabel("Text settings")
        }
        ToolbarItemGroup(placement: .bottomBar) {
            Button { sheet = .contents } label: { Image(systemName: "list.bullet") }.accessibilityLabel("Contents")
            Spacer()
            Button { model.move(by: -1) } label: { Image(systemName: "chevron.left") }
                .disabled(model.place.section == 0).accessibilityLabel("Previous chapter")
            Text("\(model.total * 100 / TextProgress.maximum)% read").font(.caption).monospacedDigit()
            Button { model.move(by: 1) } label: { Image(systemName: "chevron.right") }
                .disabled(model.place.section + 1 >= model.names.count).accessibilityLabel("Next chapter")
            Spacer()
            Button { model.definition = "" } label: { Image(systemName: "character.book.closed") }.accessibilityLabel("Dictionary")
        }
    }

    private var contents: some View {
        let entries = TextContents.entries(of: model.names)
        let current = entries.last { $0.section <= model.place.section }?.section
        return NavigationStack {
            ScrollViewReader { proxy in
                List(entries, id: \.section) { entry in
                    Button {
                        model.show(.init(section: entry.section, fraction: 0))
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
                        Circle().fill(Color(UIColor(rgb: option.colors.background)))
                            .overlay(Text("A").foregroundStyle(Color(UIColor(rgb: option.colors.text))))
                            .overlay(Circle().stroke(option == theme ? Palette.primary : Palette.outline, lineWidth: option == theme ? 3 : 1))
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
            Toggle("Book font", isOn: $usesBookFont)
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
                    ForEach(Highlight.Tint.allCases, id: \.self) { Text($0.rawValue.capitalized) }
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
                    library.update(highlight)
                    dismiss()
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
