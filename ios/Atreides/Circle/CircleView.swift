import SwiftUI
import UniformTypeIdentifiers

/// The shared space of the user and their friends, in the library.
struct CircleView: View {
    private enum Section: String, CaseIterable { case shelf = "Our shelf", together = "Together", notes = "Notes" }

    @EnvironmentObject private var circle: CircleStore
    @State private var section = Section.shelf
    @State private var isForMe = false
    @State private var isAdding = false
    @State private var isRenaming = false
    @State private var name = ""
    @State private var removing: CirclePage.Member?
    @State private var sending: FileToSend?

    var body: some View {
        if let shared = circle.circle { content(shared) } else { JoinCircle() }
    }

    private func content(_ shared: Circle) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Section", selection: $section) { ForEach(Section.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented)
            switch section {
            case .shelf: shelf(shared)
            case .together: together(shared)
            case .notes: notes(shared)
            }
        }
        .onAppear(perform: circle.catchUp)
        .fileImporter(isPresented: $isAdding, allowedContentTypes: [.json]) { if case let .success(file) = $0 { circle.add(file) } }
        .sheet(item: $sending) { ShareSheet(items: [$0.url]) }
        .alert("Change name", isPresented: $isRenaming) {
            TextField("Your name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") { if !name.isBlank { circle.rename(String(name.prefix(30))) } }
        }
        .confirmationDialog(
            "Remove \(removing?.name ?? "") from the Circle on this phone? Everything they shared goes with them. You can add them again with their file.",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible
        ) { Button("Remove", role: .destructive) { removing.map { circle.remove($0.id) } } }
    }

    private func hint(_ text: String) -> some View { Text(text).foregroundStyle(Palette.secondaryText).padding(.vertical) }

    @ViewBuilder
    private func shelf(_ shared: Circle) -> some View {
        let all = shared.shelf
        let shown = all.filter { !isForMe || $0.isFor(shared.mine.member.id) }
        if all.isEmpty { hint("Nothing recommended yet. Open a title, then tap Share to Circle.") } else { Toggle("Only for you", isOn: $isForMe) }
        if !all.isEmpty, shown.isEmpty { hint("Nobody recommended something to you in particular yet.") }
        ForEach(shown) { entry in
            NavigationLink { CircleTitleView(key: entry.id) } label: { ShelfCard(entry: entry, comments: shared.threads(of: entry.id).reduce(0) { $0 + 1 + $1.replies.count }) }
                .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func together(_ shared: Circle) -> some View {
        let reading = shared.together
        if reading.isEmpty { hint("Nobody is reading anything yet. Open a title on the shelf and say where you are with it.") }
        ForEach(reading) { entry in
            NavigationLink { CircleTitleView(key: entry.id) } label: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(entry.title.title).font(.headline)
                    ForEach(entry.readings, id: \.member.id) { ReadingRow(reading: $0) }
                }
                .card()
            }
            .buttonStyle(.plain)
        }
        Text("Members").font(.sectionTitle)
        ForEach(shared.pages, id: \.member.id) { page in
            let isMine = page.member.id == shared.mine.member.id
            HStack {
                MemberBadge(member: page.member)
                VStack(alignment: .leading) {
                    Text(isMine ? "\(page.member.name) (you)" : page.member.name)
                    if !isMine { Text("Last news: \(page.updatedAt.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(Palette.secondaryText) }
                }
                Spacer()
                if isMine {
                    Button("Edit") {
                        name = page.member.name
                        isRenaming = true
                    }
                } else {
                    Button("Remove") { removing = page.member }
                }
            }
        }
        Text("Friends see your news once you send them your Circle file, for example on WhatsApp, and they add it in their app, on iPhone or Android. Send it again whenever you have more to share.")
            .font(.subheadline).foregroundStyle(Palette.secondaryText)
        Button("Send my Circle file") { sending = circle.fileToSend().map(FileToSend.init) }.buttonStyle(PrimaryButton())
        Button("Add a friend's Circle file") { isAdding = true }.buttonStyle(.bordered)
    }

    @ViewBuilder
    private func notes(_ shared: Circle) -> some View {
        let threads = shared.threads
        if threads.isEmpty { hint("No comments yet. Open a title on the shelf and choose Read in Circle, then select a line or hold a page.") }
        ForEach(threads.filter { !$0.isResolved } + threads.filter(\.isResolved)) { thread in
            CircleThreadCard(thread: thread, lock: thread.lock(for: circle.progress(of: thread.comment.value.title)), showsTitle: true)
            NavigationLink("Open the title") { CircleTitleView(key: thread.comment.value.title.key) }.font(.footnote)
        }
    }
}

struct FileToSend: Identifiable {
    let url: URL
    var id: URL { url }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context _: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_: UIActivityViewController, context _: Context) {}
}

/// Asks for the name friends will see, before anything can be shared.
struct JoinCircle: View {
    @EnvironmentObject private var circle: CircleStore
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Read with your friends").font(.pageTitle)
            Text("Recommend manga, novels and books to each other, see how far everyone is, and leave comments on a line or a page. What you share stays on this phone until you send your Circle file to a friend.")
                .foregroundStyle(Palette.secondaryText)
            TextField("Your name", text: $name).textFieldStyle(.roundedBorder).textInputAutocapitalization(.words)
            Button("Start") { circle.join(String(name.prefix(30))) }.buttonStyle(PrimaryButton()).disabled(name.isBlank)
        }
        .padding(.vertical)
    }
}

private struct ReadingRow: View {
    let reading: Circle.Authored<CirclePage.Reading>

    var body: some View {
        HStack {
            MemberBadge(member: reading.member, size: 24)
            Text(reading.member.name).lineLimit(1)
            Spacer()
            Text(reading.value.text).foregroundStyle(Palette.secondaryText)
        }
        .font(.subheadline)
    }
}

private struct TitleCover: View {
    let title: CirclePage.Title
    var body: some View { CoverView(item: LibraryItem(sourceId: title.sourceId, url: title.url, title: title.title, author: title.author, cover: title.cover, type: title.type)) }
}

private struct ShelfCard: View {
    let entry: Circle.Entry
    let comments: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 14) {
                TitleCover(title: entry.title).frame(width: 80)
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.title.title).font(.headline).lineLimit(2)
                    Text([entry.title.type.single, entry.shares.last?.value.rating.map { "\($0)/10" }].compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(Palette.secondaryText)
                    Text("Recommended by \(entry.shares.map(\.member.name).formatted(.list(type: .and)))").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.primary)
                }
            }
            if let note = entry.shares.last?.value.note, !note.isEmpty { Text(note).lineLimit(4) }
            ForEach(entry.readings, id: \.member.id) { ReadingRow(reading: $0) }
            if comments > 0 { Text(comments == 1 ? "1 comment" : "\(comments) comments").font(.caption).foregroundStyle(Palette.secondaryText) }
        }
        .card()
        .contentShape(Rectangle())
    }
}

/// A title of the Circle: who recommended it, where everyone is with it, and what they say about it.
struct CircleTitleView: View {
    @EnvironmentObject private var circle: CircleStore
    @EnvironmentObject private var library: LibraryStore
    @State private var isCommenting = false
    let key: String

    var body: some View {
        ScrollView {
            if let shared = circle.circle, let entry = shared.entry(key) { content(shared, entry).padding(.vertical) } else {
                Text("Nobody shares this anymore.").padding(40)
            }
        }
        .contentMargin()
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle("Circle")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: circle.catchUp)
        .sheet(isPresented: $isCommenting) { if let title = circle.circle?.entry(key)?.title { CircleCommentEditor(title: title, anchor: nil) } }
    }

    private func content(_ shared: Circle, _ entry: Circle.Entry) -> some View {
        let copy = circle.copy(of: entry.title)
        let progress = circle.progress(of: entry.title)
        let mine = shared.mine.readings?.first { $0.title.key == key }?.status
        let threads = shared.threads(of: key)
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 14) {
                TitleCover(title: entry.title).frame(width: 104)
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.title.title).font(.sectionTitle)
                    if let author = entry.title.author { Text(author) }
                    Text(entry.title.type.single).foregroundStyle(Palette.secondaryText)
                }
            }
            if let copy {
                // A paper book has no pages here to write on
                if copy.sourceId != SourceId.paper, !progress.chapters.isEmpty {
                    Button("Read in Circle") { library.openInCircle(copy) }.buttonStyle(PrimaryButton())
                }
                NavigationLink("Open in my library") { TitleView(copy) }.buttonStyle(.bordered)
            } else if entry.title.type == .novel {
                NavigationLink("Find it to read") { SearchAllView(search: entry.title.title) }.buttonStyle(.bordered)
            } else {
                Text("You need your own copy of this to read it here.").foregroundStyle(Palette.secondaryText)
            }
            ForEach(entry.shares, id: \.member.id) { recommendation($0, shared) }
            Text("Where are you with it?").font(.sectionTitle)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(CirclePage.Status.allCases, id: \.self) { status in
                        Button(status.name) { circle.setReading(entry.title, status == mine ? nil : status) }
                            .padding(.horizontal, 14).frame(minHeight: 40)
                            .background(status == mine ? Palette.selected : Palette.card, in: Capsule())
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(status == mine ? .isSelected : [])
                    }
                }
            }
            ForEach(entry.readings, id: \.member.id) { ReadingRow(reading: $0) }
            Text("Discussion").font(.sectionTitle)
            if threads.isEmpty { Text("Be the first to say something.").foregroundStyle(Palette.secondaryText) }
            Button("Comment") { isCommenting = true }.buttonStyle(.bordered)
            ForEach(threads.filter { !$0.isResolved } + threads.filter(\.isResolved)) { thread in
                CircleThreadCard(thread: thread, lock: thread.lock(for: progress)) { go(to: thread, copy, progress) }
            }
        }
    }

    private func go(to thread: Circle.Thread, _ copy: LibraryItem?, _ progress: CircleProgress) {
        guard let copy, let anchor = thread.anchor, let chapter = progress.chapters(at: anchor).first else {
            circle.message = "Your copy doesn't have that chapter."
            return
        }
        library.openInCircle(copy, at: chapter, thread: thread.id)
    }

    private func recommendation(_ share: Circle.Authored<CirclePage.Share>, _ shared: Circle) -> some View {
        let recipients = shared.pages.map(\.member).filter { share.value.recipients?.contains($0.id) == true }
        let details = [share.value.rating.map { "\($0)/10" }, recipients.isEmpty ? nil : "For \(recipients.map(\.name).formatted(.list(type: .and)))"].compactMap { $0 }
        return HStack(alignment: .top) {
            MemberBadge(member: share.member)
            VStack(alignment: .leading, spacing: 4) {
                Text("Recommended by \(share.member.name)").font(.subheadline.weight(.semibold))
                if !details.isEmpty { Text(details.joined(separator: " · ")).font(.subheadline).foregroundStyle(Palette.secondaryText) }
                if !share.value.note.isEmpty { Text(share.value.note) }
            }
        }
    }
}

struct ShareToCircleView: View {
    @EnvironmentObject private var circle: CircleStore
    @Environment(\.dismiss) private var dismiss
    @State private var note = ""
    @State private var rating = 0
    @State private var recipients = Set<String>()
    let title: CirclePage.Title

    private var before: CirclePage.Share? { circle.circle?.mine.shares?.first { $0.title.key == title.key } }

    var body: some View {
        NavigationStack {
            Group {
                if let shared = circle.circle { form(shared) } else { ScrollView { JoinCircle().padding() }.background(Palette.background) }
            }
            .navigationTitle("Share to Circle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .onAppear {
            guard let before else { return }
            (note, rating, recipients) = (before.note, before.rating ?? 0, before.recipients ?? [])
        }
    }

    private func form(_ shared: Circle) -> some View {
        Form {
            Text(title.title).font(.headline)
            TextField("Why should they read it?", text: $note, axis: .vertical).lineLimit(3...8)
            Stepper("Your rating: \(rating == 0 ? "None" : "\(rating)/10")", value: $rating, in: 0...10)
            if !shared.friends.isEmpty {
                SwiftUI.Section("For") {
                    Toggle("Everyone", isOn: Binding(get: { recipients.isEmpty }, set: { if $0 { recipients = [] } }))
                    ForEach(shared.friends.map(\.member)) { friend in
                        Toggle(friend.name, isOn: Binding(get: { recipients.contains(friend.id) }, set: { if $0 { recipients.insert(friend.id) } else { recipients.remove(friend.id) } }))
                    }
                }
            }
            if before != nil {
                Button("Take back", role: .destructive) {
                    circle.unshare(title.key)
                    dismiss()
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(before == nil ? "Share" : "Save") {
                    circle.share(.init(
                        title: title, note: note.trimmingCharacters(in: .whitespacesAndNewlines), rating: rating > 0 ? rating : nil,
                        recipients: recipients, sharedAt: before?.sharedAt ?? Date()
                    ))
                    dismiss()
                }
            }
        }
    }
}
