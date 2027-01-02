import SwiftUI

struct NotesEditor: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    private let item: LibraryItem

    init(item: LibraryItem) {
        self.item = item
        _text = State(initialValue: item.notes)
    }

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .scrollContentBackground(.hidden)
                .padding(.horizontal)
                .background(Palette.background)
                .navigationTitle("Notes")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            library.update(item.id) { $0.notes = text.trimmingCharacters(in: .whitespacesAndNewlines) }
                            dismiss()
                        }
                    }
                }
        }
    }
}

struct CategoryPicker: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    let item: LibraryItem

    private var chosen: Set<Int64> { library.categoriesByItem[item.id] ?? [] }

    var body: some View {
        NavigationStack {
            List {
                ForEach(library.categories) { category in
                    Button {
                        library.setCategories(chosen.symmetricDifference([category.id]), of: item)
                    } label: {
                        HStack {
                            Text(category.name).foregroundStyle(Palette.text)
                            Spacer()
                            if chosen.contains(category.id) { Image(systemName: "checkmark") }
                        }
                    }
                    .accessibilityAddTraits(chosen.contains(category.id) ? .isSelected : [])
                }
                HStack {
                    TextField("New category", text: $name)
                    Button("Add") {
                        library.addCategory(name.trimmingCharacters(in: .whitespaces))
                        name = ""
                    }
                    .disabled(name.isBlank)
                }
            }
            .navigationTitle("Categories")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Where the categories are renamed, moved and deleted.
struct CategoriesView: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var renaming: Category?
    @State private var name = ""
    @State private var isAdding = false

    var body: some View {
        List {
            if library.categories.isEmpty { Text("Group your library, such as “Reading now” or “For later”.").foregroundStyle(Palette.secondaryText) }
            ForEach(library.categories) { category in
                Button(category.name) {
                    name = category.name
                    renaming = category
                }
                .foregroundStyle(Palette.text)
                .listRowBackground(Palette.card)
            }
            .onMove { from, to in
                var moved = library.categories
                moved.move(fromOffsets: from, toOffset: to)
                library.save(moved)
            }
            .onDelete { gone in
                var left = library.categories
                left.remove(atOffsets: gone)
                library.save(left)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Palette.background)
        .navigationTitle("Categories")
        .toolbar {
            EditButton()
            Button { name = ""; isAdding = true } label: { Image(systemName: "plus") }.accessibilityLabel("Add category")
        }
        .alert("New category", isPresented: $isAdding) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Add") { if !name.isBlank { library.addCategory(name) } }
        }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                guard let renaming, !name.isBlank else { return }
                library.save(library.categories.map { $0.id == renaming.id ? Category(id: $0.id, name: name) : $0 })
            }
        }
    }
}
