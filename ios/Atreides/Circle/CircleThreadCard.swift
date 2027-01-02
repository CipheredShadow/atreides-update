import SwiftUI

/// The first letter of a member's name.
struct MemberBadge: View {
    let member: CirclePage.Member
    var size: CGFloat = 32

    var body: some View {
        Text(member.name.prefix(1).uppercased())
            .font(.subheadline.weight(.semibold))
            .frame(width: size, height: size)
            .background(Palette.selected, in: SwiftUI.Circle())
            .accessibilityHidden(true)
    }
}

/// A conversation, or why it is still closed to the user.
struct CircleThreadCard: View {
    @EnvironmentObject private var circle: CircleStore
    @State private var isRevealed = false
    @State private var isReplying = false
    @State private var reply = ""
    @State private var deleting: String?
    let thread: Circle.Thread
    let lock: Circle.Lock?
    var showsTitle = false
    /// Shows the place it is about, or nil when that is where the user is.
    var onGo: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showsTitle { Text(thread.comment.value.title.title).font(.subheadline.weight(.semibold)).lineLimit(1) }
            if let anchor = thread.anchor { Text(anchor.place).font(.caption).foregroundStyle(Palette.secondaryText) }
            if let lock, !isRevealed {
                Label {
                    VStack(alignment: .leading) {
                        Text("\(thread.comment.member.name) left a comment")
                        Text(lock.text).font(.subheadline).foregroundStyle(Palette.secondaryText)
                    }
                } icon: { Image(systemName: "lock") }
                if lock == .atPlace { Button("Show anyway") { isRevealed = true } }
            } else {
                conversation
            }
        }
        .buttonStyle(.borderless)
        .card()
        .confirmationDialog("Delete this comment? This can't be undone.", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) { deleting.map(circle.deleteComment) }
        }
    }

    @ViewBuilder
    private var conversation: some View {
        if let quote = thread.anchor?.text?.quote { Text(quote).italic().lineLimit(4).foregroundStyle(Palette.secondaryText) }
        ForEach([thread.comment] + thread.replies, id: \.value.id) { comment in
            HStack(alignment: .top) {
                MemberBadge(member: comment.member)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(comment.member.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(comment.value.writtenAt.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(Palette.secondaryText)
                    }
                    Text(comment.value.text)
                }
                Spacer(minLength: 0)
                if comment.member.id == circle.circle?.mine.member.id {
                    Button { deleting = comment.value.id } label: { Image(systemName: "trash") }.accessibilityLabel("Delete comment")
                }
            }
        }
        if thread.isResolved { Label("Settled", systemImage: "checkmark.circle").font(.caption).foregroundStyle(Palette.primary) }
        if isReplying {
            TextField("Reply", text: $reply, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(1...6)
            HStack(spacing: 20) {
                Button("Post") {
                    circle.comment(.init(title: thread.comment.value.title, text: reply.trimmingCharacters(in: .whitespacesAndNewlines), parentId: thread.id))
                    reply = ""
                    isReplying = false
                }
                .disabled(reply.isBlank)
                Button("Cancel") { isReplying = false }
            }
        } else {
            HStack(spacing: 20) {
                Button("Reply") { isReplying = true }
                Button(thread.isResolved ? "Reopen" : "Mark as settled") { circle.setResolved(thread.id, !thread.isResolved) }
                if thread.anchor != nil, let onGo { Button("Go there", action: onGo) }
            }
        }
    }
}

/// Writes a comment, on `anchor` or on the whole title without one.
struct CircleCommentEditor: View {
    private enum Opening { case now, afterChapter, onDate }

    @EnvironmentObject private var circle: CircleStore
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var opening = Opening.now
    @State private var chapter: String
    @State private var date = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date()))!
    @FocusState private var isTyping: Bool
    let title: CirclePage.Title
    let anchor: CirclePage.Anchor?

    init(title: CirclePage.Title, anchor: CirclePage.Anchor?) {
        self.title = title
        self.anchor = anchor
        _chapter = State(initialValue: anchor.flatMap { $0.chapterNumber >= 0 ? $0.chapterNumber.formatted(.number.grouping(.never)) : nil } ?? "")
    }

    private var number: Double? { Double(chapter.replacingOccurrences(of: ",", with: ".")) }

    private var rightAway: String {
        guard let anchor else { return "Right away" }
        return anchor.isWholeChapter && title.type != .book ? "Once they finish the chapter" : "Once they get here"
    }

    var body: some View {
        NavigationStack {
            Form {
                if let quote = anchor?.text?.quote { Text(quote).italic().lineLimit(4) } else if let anchor { Text(anchor.place) }
                TextField("Your comment", text: $text, axis: .vertical).lineLimit(3...8).focused($isTyping)
                Picker("When can friends open it?", selection: $opening) {
                    Text(rightAway).tag(Opening.now)
                    if title.type != .book { Text("After a chapter").tag(Opening.afterChapter) }
                    Text("On a date").tag(Opening.onDate)
                }
                .pickerStyle(.inline)
                if opening == .afterChapter { TextField("Chapter number", text: $chapter).keyboardType(.decimalPad) }
                if opening == .onDate { DatePicker("Opens", selection: $date, in: Date()..., displayedComponents: .date) }
            }
            .navigationTitle("Comment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Post") {
                        circle.comment(.init(
                            title: title, text: text.trimmingCharacters(in: .whitespacesAndNewlines), anchor: anchor,
                            opensAfterChapter: opening == .afterChapter ? number : nil,
                            opensOn: opening == .onDate ? Calendar.current.startOfDay(for: date) : nil
                        ))
                        dismiss()
                    }
                    .disabled(text.isBlank || (opening == .afterChapter && number == nil))
                }
            }
        }
        .onAppear { isTyping = true }
        .presentationDetents([.medium, .large])
    }
}

/// What was written on the chapter being read.
struct CircleThreadList: View {
    @Environment(\.dismiss) private var dismiss
    let threads: [Circle.Thread]
    let progress: CircleProgress
    /// Whether the places they are about are on screen.
    var areHere = false
    let add: [(name: String, run: () -> Void)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    if threads.isEmpty { Text("No comments here yet").foregroundStyle(Palette.secondaryText).padding() }
                    ForEach(threads) { CircleThreadCard(thread: $0, lock: $0.lock(for: progress, isAtPlace: areHere)) }
                    ForEach(add, id: \.name) { option in Button(option.name, action: option.run).buttonStyle(.bordered) }
                }
                .padding()
            }
            .background(Palette.background)
            .navigationTitle("Comments")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }
}
