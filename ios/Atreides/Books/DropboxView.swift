import SwiftUI

struct DropboxView: View {
    @EnvironmentObject private var dropbox: DropboxStore
    @EnvironmentObject private var library: LibraryStore
    @State private var search = ""

    private var shown: [DropboxStore.Book] {
        dropbox.books.filter { book in
            search.isEmpty || "\(book.name) \(dropbox.item(of: book)?.title ?? "")".localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        ScrollView {
            if dropbox.isLoggedIn { books } else {
                VStack(spacing: 12) {
                    Text("Read the books in your Dropbox").font(.sectionTitle).multilineTextAlignment(.center)
                    Text("You log in on Dropbox's own page. The app can only read files, not change them.")
                        .multilineTextAlignment(.center).foregroundStyle(Palette.secondaryText)
                    Button("Log in to Dropbox") { Task { await dropbox.login() } }.buttonStyle(PrimaryButton())
                    if let problem = dropbox.problem { Text(problem).font(.footnote) }
                }
                .padding(.top, 80)
            }
        }
        .contentMargin()
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle("Dropbox books")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search)
        .refreshable { dropbox.sync() }
        .task { if dropbox.books.isEmpty { dropbox.sync() } }
        .toolbar { NavigationLink { DropboxSettings() } label: { Image(systemName: "gearshape") }.accessibilityLabel("Dropbox settings") }
    }

    @ViewBuilder
    private var books: some View {
        if let progress = dropbox.progress {
            ProgressView("Looking into \(progress.done + 1) of \(progress.total) books", value: Double(progress.done), total: Double(progress.total)).card()
        }
        if let problem = dropbox.problem {
            VStack(alignment: .leading) {
                Text(problem)
                Button("Try again") { dropbox.sync() }.buttonStyle(.bordered)
            }
            .card()
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 14, alignment: .top)], spacing: 20) {
            ForEach(shown) { book in
                if let item = dropbox.item(of: book), item.isInitialized {
                    NavigationLink { TitleView(item) } label: { cell(item, item.addedAt == nil ? item.author : "In library") }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Read") { library.open(item) }
                            if item.addedAt == nil { Button("Add to library") { library.setInLibrary(true, item) } }
                        }
                } else {
                    cell(LibraryItem(sourceId: SourceId.dropbox, url: book.url, title: book.title, type: .book), dropbox.unreadable[book.id])
                }
            }
        }
        .padding(.vertical)
    }

    private func cell(_ item: LibraryItem, _ text: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverView(item: item)
            Text(item.title).font(.subheadline.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading)
            if let text { Text(text).font(.caption).foregroundStyle(Palette.secondaryText).lineLimit(3) }
        }
    }
}

struct DropboxSettings: View {
    @EnvironmentObject private var dropbox: DropboxStore
    @State private var folder = ""

    var body: some View {
        Form {
            Section {
                if dropbox.isLoggedIn {
                    LabeledContent("Logged in as", value: dropbox.account)
                    Button("Log out", role: .destructive) { Task { await dropbox.logout() } }
                } else {
                    Button("Log in to Dropbox") { Task { await dropbox.login() } }
                }
            }
            Section {
                TextField("All of Dropbox", text: $folder).autocorrectionDisabled().textInputAutocapitalization(.never).onSubmit(save)
            } header: {
                Text("Folder")
            } footer: {
                Text("Only books in this folder are shown, such as Books/Novels.")
            }
            Section {
                Toggle("Keep all books on this device", isOn: Binding(get: { dropbox.keepsBooks }, set: { dropbox.keepsBooks = $0; dropbox.sync() }))
                Toggle("Use mobile data for covers", isOn: Binding(get: { dropbox.usesMobileData }, set: { dropbox.usesMobileData = $0; dropbox.sync() }))
                if dropbox.keptSize > 0 { LabeledContent("Space used", value: ByteCountFormatter.string(fromByteCount: dropbox.keptSize, countStyle: .file)) }
            } footer: {
                Text("Otherwise books open from Dropbox, and only the last one stays here.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Palette.background)
        .navigationTitle("Dropbox")
        .onAppear { folder = dropbox.folder }
        .onDisappear(perform: save)
    }

    private func save() {
        guard folder != dropbox.folder else { return }
        dropbox.folder = folder
        dropbox.sync()
    }
}
