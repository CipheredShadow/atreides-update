import SwiftUI

/// Where the novel extensions of LNReader are installed, updated and removed.
struct NovelExtensionsView: View {
    @EnvironmentObject private var novels: NovelStore
    @AppStorage("novel_languages") private var languages = "English"
    @State private var search = ""
    @State private var configuring: NovelPlugin?

    private var allLanguages: [String] { Set(novels.available.map(\.language)).sorted() }
    private var chosen: Set<String> { Set(languages.split(separator: "|").map(String.init)) }

    private var others: [NovelListing] {
        novels.available.filter { listing in
            chosen.contains(listing.language) && !novels.installed.contains { $0.id == listing.id } && matches(listing)
        }
    }

    private func matches(_ listing: NovelListing) -> Bool { search.isEmpty || listing.name.localizedCaseInsensitiveContains(search) }

    var body: some View {
        List {
            if !novels.updates.isEmpty {
                Section("Updates") {
                    ForEach(novels.updates) { row($0, "Update") }
                    Button("Update all") { Task { await novels.updateAll() } }
                }
                .listRowBackground(Palette.card)
            }
            if !novels.installed.isEmpty {
                Section("Installed") {
                    ForEach(novels.installed.filter { matches($0.listing) }) { plugin in
                        HStack {
                            name(plugin.listing)
                            Spacer()
                            if !plugin.details.settings.isEmpty {
                                Button { configuring = plugin } label: { Image(systemName: "gearshape") }.accessibilityLabel("Settings of \(plugin.listing.name)")
                            }
                        }
                        .buttonStyle(.borderless)
                        .swipeActions { Button("Remove", role: .destructive) { novels.uninstall(plugin) } }
                        .contextMenu { Button("Remove", role: .destructive) { novels.uninstall(plugin) } }
                    }
                }
                .listRowBackground(Palette.card)
            }
            Section("Available") {
                if novels.isRefreshing, novels.available.isEmpty { ProgressView() }
                ForEach(others) { row($0, "Install") }
                if !novels.isRefreshing, others.isEmpty { Text(novels.available.isEmpty ? "Pull down to load the list." : "Nothing more here.") }
            }
            .listRowBackground(Palette.card)
        }
        .scrollContentBackground(.hidden)
        .background(Palette.background)
        .navigationTitle("Novel extensions")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search)
        .refreshable { await novels.refresh() }
        .task { if novels.available.isEmpty { await novels.refresh() } }
        .toolbar {
            Menu {
                ForEach(allLanguages, id: \.self) { language in
                    Toggle(language, isOn: Binding(get: { chosen.contains(language) }, set: { isOn in
                        languages = (isOn ? chosen.union([language]) : chosen.subtracting([language])).sorted().joined(separator: "|")
                    }))
                }
            } label: {
                Image(systemName: "character.bubble")
            }
            .accessibilityLabel("Languages")
            NavigationLink { RepositoriesView() } label: { Image(systemName: "tray.full") }.accessibilityLabel("Repositories")
        }
        .alert("Something went wrong", isPresented: Binding(get: { novels.problem != nil }, set: { if !$0 { novels.problem = nil } })) {
            Button("OK") {}
        } message: {
            Text(novels.problem ?? "")
        }
        .sheet(item: $configuring) { PluginSettings(plugin: $0) }
    }

    private func name(_ listing: NovelListing) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: listing.iconUrl.flatMap(URL.init(string:))) { $0.resizable().scaledToFit() } placeholder: { Palette.selected }
                .frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .accessibilityHidden(true)
            VStack(alignment: .leading) {
                Text(listing.name)
                Text("\(listing.language) · \(listing.version)").font(.caption).foregroundStyle(Palette.secondaryText)
            }
        }
    }

    private func row(_ listing: NovelListing, _ action: String) -> some View {
        HStack {
            name(listing)
            Spacer()
            if novels.changing.contains(listing.id) { ProgressView() } else {
                Button(action) { Task { await novels.install(listing) } }.buttonStyle(.bordered)
            }
        }
    }
}

private struct PluginSettings: View {
    @EnvironmentObject private var novels: NovelStore
    @Environment(\.dismiss) private var dismiss
    @State private var values: [String: JSON] = [:]
    let plugin: NovelPlugin

    private var storage: PluginStorage { PluginStorage(sourceId: plugin.sourceId) }

    var body: some View {
        NavigationStack {
            Form { PluginForm(fields: plugin.details.settings, values: $values) }
                .navigationTitle(plugin.listing.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            storage.settings = values.mapValues(\.any).filter { !($0.value is NSNull) }
                            novels.forget(plugin.sourceId)
                            dismiss()
                        }
                    }
                }
        }
        .onAppear {
            let data = try? JSONSerialization.data(withJSONObject: storage.settings)
            values = data.flatMap { try? JSONDecoder().decode([String: JSON].self, from: $0) } ?? [:]
        }
    }
}

struct RepositoriesView: View {
    @EnvironmentObject private var novels: NovelStore
    @State private var address = ""
    @State private var isAdding = false

    var body: some View {
        List {
            Section {
                ForEach(novels.repositories, id: \.self) { Text($0).font(.footnote) }
                    .onDelete { gone in
                        novels.repositories.remove(atOffsets: gone)
                        Task { await novels.refresh() }
                    }
            } footer: {
                Text("Extensions run code from these addresses, so only add ones you trust.")
            }
            Section {
                TextField("https://…/plugins.min.json", text: $address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Add") {
                    isAdding = true
                    Task {
                        await novels.addRepository(address)
                        if novels.problem == nil { address = "" }
                        isAdding = false
                    }
                }
                .disabled(address.isBlank || isAdding)
                if !novels.repositories.contains(NovelStore.lnreader) {
                    Button("Add LNReader's extensions") { Task { await novels.addRepository(NovelStore.lnreader) } }
                }
            }
        }
        .navigationTitle("Repositories")
        .alert("Something went wrong", isPresented: Binding(get: { novels.problem != nil }, set: { if !$0 { novels.problem = nil } })) {
            Button("OK") {}
        } message: {
            Text(novels.problem ?? "")
        }
    }
}
