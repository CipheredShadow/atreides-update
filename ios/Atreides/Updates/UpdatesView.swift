import SwiftUI

struct UpdatesView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var updater: UpdateStore
    @EnvironmentObject private var downloads: DownloadStore
    @State private var updates: [ChapterUpdate] = []
    @State private var showsFailures = false

    private var days: [(Date, [ChapterUpdate])] {
        Dictionary(grouping: updates) { Calendar.current.startOfDay(for: $0.chapter.fetchedAt) }.sorted { $0.key > $1.key }
    }

    var body: some View {
        List {
            if let progress = updater.progress {
                ProgressView("Checking \(progress.done) of \(progress.total)", value: Double(progress.done), total: Double(progress.total))
                    .listRowBackground(Palette.card)
            }
            if !updater.failures.isEmpty {
                Button("\(updater.failures.count) couldn't be checked") { showsFailures = true }.listRowBackground(Palette.card)
            }
            if updates.isEmpty {
                Text("New chapters of the novels in your library appear here. Pull down to check now.")
                    .foregroundStyle(Palette.secondaryText)
                    .listRowBackground(Color.clear)
            }
            ForEach(days, id: \.0) { day, updates in
                Section(day.formatted(date: .abbreviated, time: .omitted)) {
                    ForEach(updates) { update in
                        Button { library.open(update.chapter, of: update.item) } label: {
                            HStack(spacing: 12) {
                                CoverView(item: update.item).frame(width: 40)
                                VStack(alignment: .leading) {
                                    Text(update.item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                    Text(update.chapter.name).font(.subheadline).lineLimit(1)
                                }
                                Spacer()
                                if update.chapter.isDownloaded { Image(systemName: "arrow.down.circle.fill").foregroundStyle(Palette.primary) }
                            }
                            .opacity(update.chapter.isRead ? 0.5 : 1)
                        }
                        .foregroundStyle(Palette.text)
                        .swipeActions(edge: .leading) {
                            Button(update.chapter.isRead ? "Unread" : "Read") { library.setRead(!update.chapter.isRead, [update.chapter]) }.tint(Palette.primary)
                        }
                        .swipeActions { if !update.chapter.isDownloaded { Button("Download") { downloads.add([update.chapter]) } } }
                    }
                }
                .listRowBackground(Palette.card)
            }
        }
        .scrollContentBackground(.hidden)
        .refreshable { await updater.run() }
        .onAppear(perform: load)
        .onReceive(library.objectWillChange.debounce(for: .milliseconds(200), scheduler: RunLoop.main)) { _ in load() }
        .sheet(isPresented: $showsFailures) {
            NavigationStack {
                List(updater.failures) { failure in
                    VStack(alignment: .leading) {
                        Text(failure.item.title).font(.headline)
                        Text(failure.reason).font(.footnote).foregroundStyle(Palette.secondaryText)
                    }
                }
                .navigationTitle("Not checked")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { showsFailures = false } }
            }
        }
    }

    private func load() { library.attempt { updates = try library.database.updates() } }
}

struct HistoryView: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var entries: [HistoryEntry] = []
    @State private var search = ""
    @State private var isClearing = false

    private var days: [(Date, [HistoryEntry])] {
        let shown = entries.filter { search.isEmpty || $0.item.title.localizedCaseInsensitiveContains(search) }
        return Dictionary(grouping: shown) { Calendar.current.startOfDay(for: $0.readAt) }.sorted { $0.key > $1.key }
    }

    var body: some View {
        List {
            if entries.isEmpty { Text("What you read appears here.").foregroundStyle(Palette.secondaryText).listRowBackground(Color.clear) }
            ForEach(days, id: \.0) { day, entries in
                Section(day.formatted(date: .abbreviated, time: .omitted)) {
                    ForEach(entries) { entry in
                        Button { library.open(entry.chapter, of: entry.item) } label: {
                            HStack(spacing: 12) {
                                CoverView(item: entry.item).frame(width: 40)
                                VStack(alignment: .leading) {
                                    Text(entry.item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                    Text("\(entry.item.type == .book ? entry.item.progressText : entry.chapter.name) · \(entry.readAt.formatted(date: .omitted, time: .shortened))")
                                        .font(.caption).lineLimit(1).foregroundStyle(Palette.secondaryText)
                                }
                            }
                        }
                        .foregroundStyle(Palette.text)
                        .swipeActions { Button("Remove", role: .destructive) { remove(entry.chapter.id) } }
                    }
                }
                .listRowBackground(Palette.card)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Palette.background)
        .navigationTitle("History")
        .searchable(text: $search)
        .toolbar { Button("Clear") { isClearing = true }.disabled(entries.isEmpty) }
        .confirmationDialog("Clear the whole history?", isPresented: $isClearing, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { remove(nil) }
        } message: {
            Text("What you read stays marked as read.")
        }
        .onAppear(perform: load)
    }

    private func remove(_ chapter: Int64?) {
        library.attempt { try library.database.removeHistory(of: chapter) }
        load()
        library.reload()
    }

    private func load() { library.attempt { entries = try library.database.history() } }
}

struct DownloadsView: View {
    @EnvironmentObject private var downloads: DownloadStore

    var body: some View {
        List {
            if let notice = downloads.notice { Text(notice).listRowBackground(Palette.card) }
            if downloads.queue.isEmpty { Text("Nothing is being downloaded.").foregroundStyle(Palette.secondaryText) }
            ForEach(downloads.queue) { entry in
                HStack {
                    VStack(alignment: .leading) {
                        Text(entry.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(entry.chapter.name).font(.subheadline).lineLimit(1)
                        if let problem = entry.problem { Text(problem).font(.caption).foregroundStyle(Palette.accent) }
                    }
                    Spacer()
                    if downloads.current == entry.id { ProgressView() }
                }
                .listRowBackground(Palette.card)
                .swipeActions { Button("Remove", role: .destructive) { downloads.remove(entry.id) } }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Palette.background)
        .navigationTitle("Downloads")
        .toolbar {
            if !downloads.queue.isEmpty {
                Button(downloads.isPaused ? "Resume" : "Pause") { downloads.isPaused ? downloads.resume() : downloads.pause() }
                Button("Clear", action: downloads.clear)
            }
        }
    }
}
