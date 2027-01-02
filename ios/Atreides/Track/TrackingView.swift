import SwiftUI

/// The trackers of one title.
struct TrackingView: View {
    @EnvironmentObject private var tracking: TrackStore
    @Environment(\.dismiss) private var dismiss
    let item: LibraryItem

    var body: some View {
        NavigationStack {
            List {
                if tracking.trackers(for: item).isEmpty {
                    Text("Log in to a tracker for \(item.type.title.lowercased()) in You > Settings > Tracking first.")
                }
                ForEach(tracking.trackers(for: item), id: \.id) { tracker in
                    Section {
                        if let track = tracking.tracks(of: item.id).first(where: { $0.trackerId == tracker.id }) {
                            TrackRows(track: track, tracker: tracker)
                        } else {
                            NavigationLink("Find this title") { TrackSearchView(item: item, tracker: tracker) }
                        }
                    } header: {
                        HStack {
                            Text(tracker.name)
                            Spacer()
                            if tracking.busy.contains(tracker.id) { ProgressView() }
                        }
                    }
                }
            }
            .navigationTitle("Tracking")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .refreshable { await tracking.refresh(item) }
            .alert("Something went wrong", isPresented: Binding(get: { tracking.problem != nil }, set: { if !$0 { tracking.problem = nil } })) {
                Button("OK") {}
            } message: {
                Text(tracking.problem ?? "")
            }
        }
    }
}

private struct TrackRows: View {
    @EnvironmentObject private var tracking: TrackStore
    @State private var isTyping = false
    @State private var typed = ""
    @State private var isRemoving = false
    let track: Track
    let tracker: any Tracker

    private var account: TrackAccount { tracking.accounts[tracker.id] ?? TrackAccount(id: "", name: "") }

    private func change(_ body: (inout Track) -> Void) {
        var changed = track
        body(&changed)
        Task { await tracking.save(changed) }
    }

    var body: some View {
        if let url = URL(string: track.url) { Link(track.title, destination: url).font(.headline) }
        Picker("Status", selection: Binding(get: { track.status }, set: { status in
            change {
                $0.status = status
                if status == .completed {
                    if $0.total > 0 { $0.progress = Double($0.total) }
                    $0.finishedAt = $0.finishedAt ?? Date()
                }
            }
        })) { ForEach(tracker.statuses, id: \.self) { Text($0.name) } }
        Button {
            typed = track.progress.formatted(.number.grouping(.never))
            isTyping = true
        } label: {
            LabeledContent(tracker.countsPages ? "Page" : "Chapter", value: "\(track.progress.formatted())\(track.total > 0 ? " of \(track.total)" : "")")
        }
        .foregroundStyle(Palette.text)
        .alert(tracker.countsPages ? "Page" : "Chapter", isPresented: $isTyping) {
            TextField("Number", text: $typed).keyboardType(.numberPad)
            Button("Cancel", role: .cancel) {}
            Button("Save") { if let number = Int(typed) { change { TrackStore.advance(&$0, to: Double(number)) } } }
        }
        Menu {
            ForEach(tracker.scores(account).reversed(), id: \.value) { score in Button(score.name) { change { $0.score = score.value } } }
            Button("None") { change { $0.score = 0 } }
        } label: {
            LabeledContent("Score", value: tracker.scoreName(track.score, account))
        }
        .foregroundStyle(Palette.text)
        if tracker.hasDates {
            date("Started", track.startedAt) { value in change { $0.startedAt = value } }
            date("Finished", track.finishedAt) { value in change { $0.finishedAt = value } }
        }
        Button("Remove", role: .destructive) { isRemoving = true }
            .confirmationDialog("Stop tracking on \(tracker.name)?", isPresented: $isRemoving, titleVisibility: .visible) {
                Button("Only in Atreides") { Task { await tracking.remove(track, everywhere: false) } }
                Button("Also from my list on \(tracker.name)", role: .destructive) { Task { await tracking.remove(track, everywhere: true) } }
            }
    }

    @ViewBuilder
    private func date(_ name: String, _ value: Date?, _ set: @escaping (Date?) -> Void) -> some View {
        if let value {
            DatePicker(name, selection: Binding(get: { value }, set: { set($0) }), in: ...Date(), displayedComponents: .date)
                .contextMenu { Button("Remove the date") { set(nil) } }
        } else {
            Button { set(Date()) } label: { LabeledContent(name, value: "Not set") }.foregroundStyle(Palette.text)
        }
    }
}

private struct TrackSearchView: View {
    @EnvironmentObject private var tracking: TrackStore
    @Environment(\.dismiss) private var dismiss
    @State private var query: String
    @State private var results: [TrackResult]?
    @State private var problem: String?
    @State private var binding: Int64?
    let item: LibraryItem
    let tracker: any Tracker

    init(item: LibraryItem, tracker: any Tracker) {
        self.item = item
        self.tracker = tracker
        _query = State(initialValue: item.title)
    }

    var body: some View {
        List {
            if let problem {
                Text(problem)
                Button("Try again") { Task { await search() } }
            } else if let results {
                if results.isEmpty { Text("Nothing found. Try a shorter title.") }
                ForEach(results) { result in
                    Button { Task { await bind(result) } } label: {
                        HStack(alignment: .top, spacing: 12) {
                            AsyncImage(url: result.cover.flatMap(URL.init(string:))) { $0.resizable().scaledToFill() } placeholder: { Palette.selected }
                                .frame(width: 56, height: 84)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(result.title).font(.headline)
                                Text(result.details).font(.caption).foregroundStyle(Palette.secondaryText)
                                Text(result.summary).font(.footnote).lineLimit(3)
                            }
                            if binding == result.id { ProgressView() }
                        }
                    }
                    .foregroundStyle(Palette.text)
                    .disabled(binding != nil)
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(tracker.name)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
        .onSubmit(of: .search) { Task { await search() } }
        .task { await search() }
    }

    private func search() async {
        problem = nil
        results = nil
        do { results = try await tracker.search(query, type: item.type) } catch { problem = error.localizedDescription }
    }

    private func bind(_ result: TrackResult) async {
        binding = result.id
        do {
            try await tracking.bind(result, to: item, tracker)
            dismiss()
        } catch {
            tracking.problem = error.localizedDescription
        }
        binding = nil
    }
}

struct TrackingSettings: View {
    @EnvironmentObject private var tracking: TrackStore
    @State private var novelList: WebPageLink?
    @State private var leaving: Int64?

    var body: some View {
        List {
            Section {
                ForEach(tracking.trackers, id: \.id) { tracker in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(tracker.name)
                            Text(tracking.accounts[tracker.id].map { "Logged in as \($0.name)" } ?? "For \(ContentType.allCases.filter(tracker.types.contains).map { $0.title.lowercased() }.joined(separator: " and "))")
                                .font(.caption).foregroundStyle(Palette.secondaryText)
                        }
                        Spacer()
                        if tracking.busy.contains(tracker.id) { ProgressView() } else if tracking.isLoggedIn(tracker) {
                            Button("Log out") { leaving = tracker.id }
                        } else {
                            Button("Log in") {
                                if tracker is NovelList { novelList = .init(url: NovelList.loginURL) } else { Task { await tracking.login(tracker) } }
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                }
            } footer: {
                Text("You log in on the site of each tracker. For NovelList, tap Close once you are logged in.")
            }
            .listRowBackground(Palette.card)
            Section {
                Toggle("Update automatically", isOn: Binding(get: { tracking.isAutomatic }, set: { tracking.isAutomatic = $0 }))
            } footer: {
                Text("Tells your trackers when you finish a chapter or get further in a book. Nothing is sent in incognito mode.")
            }
            .listRowBackground(Palette.card)
        }
        .scrollContentBackground(.hidden)
        .background(Palette.background)
        .navigationTitle("Tracking")
        .sheet(item: $novelList) { link in
            WebSheet(link: link) { if let tracker = tracking.trackers.first(where: { $0 is NovelList }) { Task { await tracking.login(tracker) } } }
        }
        .confirmationDialog("Log out?", isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } })) {
            Button("Log out", role: .destructive) { if let leaving, let tracker = tracking.tracker(leaving) { Task { await tracking.logout(tracker) } } }
        }
        .alert("Something went wrong", isPresented: Binding(get: { tracking.problem != nil }, set: { if !$0 { tracking.problem = nil } })) {
            Button("OK") {}
        } message: {
            Text(tracking.problem ?? "")
        }
    }
}
