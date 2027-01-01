import SwiftUI

/// Goes on with a title on another source, where it has other addresses.
struct MoveView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var novels: NovelStore
    @Environment(\.dismiss) private var dismiss
    @State private var results: [(plugin: NovelPlugin, items: [LibraryItem], problem: String?)] = []
    @State private var isSearching = true
    @State private var chosen: LibraryItem?
    @State private var isMoving = false
    @State private var problem: String?
    let item: LibraryItem

    var body: some View {
        NavigationStack {
            List {
                if novels.installed.isEmpty { Text("Install a novel extension in Discover first.") }
                ForEach(results, id: \.plugin.id) { result in
                    Section(result.plugin.listing.name) {
                        if let problem = result.problem { Text(problem).font(.footnote) } else if result.items.isEmpty { Text("Nothing found").font(.footnote) }
                        ForEach(result.items.prefix(6), id: \.gridId) { found in
                            Button { chosen = found } label: {
                                HStack {
                                    CoverView(item: found).frame(width: 44)
                                    Text(found.title)
                                }
                            }
                            .foregroundStyle(Palette.text)
                        }
                    }
                }
                if isSearching { ProgressView() }
            }
            .disabled(isMoving)
            .overlay { if isMoving { ProgressView("Moving").padding(30).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12)) } }
            .navigationTitle("Move to another source")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Cancel") { dismiss() } }
            .confirmationDialog(
                "Move to “\(chosen?.title ?? "")”?", isPresented: Binding(get: { chosen != nil }, set: { if !$0 { chosen = nil } }), titleVisibility: .visible, presenting: chosen
            ) { target in
                Button("Move") { Task { await move(to: target) } }
            } message: { _ in
                Text("What you read, your categories, notes, rating and trackers go with it. Downloads and highlights stay with the old one.")
            }
            .alert("It couldn't be moved", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) { Button("OK") {} } message: { Text(problem ?? "") }
        }
        .task { await search() }
    }

    private func search() async {
        for plugin in novels.installed where plugin.sourceId != item.sourceId {
            do {
                results.append((plugin, try await novels.novels(of: plugin.sourceId, .search(item.title), page: 1), nil))
            } catch {
                results.append((plugin, [], error.localizedDescription))
            }
            if Task.isCancelled { return }
        }
        isSearching = false
    }

    private func move(to found: LibraryItem) async {
        isMoving = true
        defer { isMoving = false }
        do {
            let target = try library.database.keep(found)
            try await novels.update(target)
            try library.database.move(item.id, to: target.id)
            library.reload()
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}

extension LibraryDatabase {
    /// Puts one title in the place of another.
    func move(_ old: Int64, to new: Int64) throws {
        try database.transaction {
            guard var source = try item(old), var target = try item(new), old != new else { return }
            let before = try chapters(of: old)
            let after = try chapters(of: new)
            let read = Set(before.filter(\.isRead).compactMap(\.number))
            let last = read.max() ?? -1
            // Sources split chapters differently, so all up to the last one that was read count
            try setRead(true, of: after.filter { chapter in chapter.number.map { $0 <= last } == true }.map(\.id))
            let marked = Set(before.filter(\.isBookmarked).compactMap(\.number))
            for chapter in after where chapter.number.map(marked.contains) == true { try setBookmarked(true, of: chapter.id) }
            if let opened = source.openedAt, let current = after.last(where: { ($0.number ?? -1) > last }) ?? after.first {
                try restoreHistory(of: current, readAt: opened, milliseconds: 0)
            }
            target.addedAt = source.addedAt ?? Date()
            target.type = source.type
            target.notes = target.notes.isEmpty ? source.notes : target.notes
            target.halfStars = target.halfStars ?? source.halfStars
            target.chapterFlags = source.chapterFlags
            target.readerFlags = source.readerFlags
            try update(target)
            try setCategories(try categoriesByItem()[old] ?? [], of: new)
            for var row in try tracks(of: old) {
                row.track.itemId = new
                try save(row)
                try deleteTrack(row.track.id)
            }
            try database.run("UPDATE reading_session SET manga_id = ? WHERE manga_id = ?", new, old)
            source.addedAt = nil
            try update(source)
        }
    }
}
