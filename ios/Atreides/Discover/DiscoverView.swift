import SwiftUI
import UniformTypeIdentifiers

struct DiscoverView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var novels: NovelStore
    @State private var isChoosing = false
    @State private var isAdding = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Your books").font(.sectionTitle)
                Button { isChoosing = true } label: {
                    HStack(spacing: 16) {
                        Image(systemName: "folder.badge.plus").font(.title2).foregroundStyle(Palette.primary)
                        VStack(alignment: .leading) {
                            Text("Files on this device").font(.headline)
                            Text("Choose EPUB, PDF, CBZ and ZIP files").font(.subheadline).foregroundStyle(Palette.secondaryText)
                        }
                        Spacer()
                        if isAdding { ProgressView() }
                    }
                    .card()
                }
                .buttonStyle(.plain)

                NavigationLink { DropboxView() } label: {
                    HStack(spacing: 16) {
                        Image(systemName: "cloud").font(.title2).foregroundStyle(Palette.primary)
                        VStack(alignment: .leading) {
                            Text("Dropbox books").font(.headline)
                            Text("Read from the cloud").font(.subheadline).foregroundStyle(Palette.secondaryText)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(Palette.secondaryText)
                    }
                    .card()
                }
                .buttonStyle(.plain)

                NavigationLink { PaperBooksView() } label: {
                    HStack(spacing: 16) {
                        Image(systemName: "text.book.closed").font(.title2).foregroundStyle(Palette.primary)
                        VStack(alignment: .leading) {
                            Text("Paper books").font(.headline)
                            Text("Track the books on your shelf").font(.subheadline).foregroundStyle(Palette.secondaryText)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(Palette.secondaryText)
                    }
                    .card()
                }
                .buttonStyle(.plain)

                HStack {
                    Text("Novels").font(.sectionTitle)
                    Spacer()
                    NavigationLink { NovelExtensionsView() } label: {
                        Text(novels.updates.isEmpty ? "Extensions" : "Extensions (\(novels.updates.count))")
                    }
                }
                if novels.installed.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Install an extension to find novels on its site.").foregroundStyle(Palette.secondaryText)
                        NavigationLink("Browse extensions") { NovelExtensionsView() }.buttonStyle(PrimaryButton())
                    }
                    .card()
                } else {
                    NavigationLink { SearchAllView() } label: { Label("Search all", systemImage: "magnifyingglass").card() }.buttonStyle(.plain)
                    ForEach(novels.installed) { plugin in
                        NavigationLink { SourceView(source: plugin.sourceId) } label: {
                            HStack(spacing: 12) {
                                AsyncImage(url: plugin.listing.iconUrl.flatMap(URL.init(string:))) { $0.resizable().scaledToFit() } placeholder: { Palette.selected }
                                    .frame(width: 32, height: 32)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading) {
                                    Text(plugin.listing.name).font(.headline)
                                    Text(plugin.listing.language).font(.caption).foregroundStyle(Palette.secondaryText)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(Palette.secondaryText)
                            }
                            .card()
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.vertical)
        }
        .contentMargin()
        .task { if !novels.installed.isEmpty, novels.available.isEmpty { await novels.refresh() } }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.epub, .pdf, .zip] + [UTType(filenameExtension: "cbz")].compactMap { $0 }, allowsMultipleSelection: true) { result in
            switch result {
            case let .success(urls):
                Task {
                    isAdding = true
                    await library.add(urls)
                    isAdding = false
                }
            case let .failure(error): library.problem = error.localizedDescription
            }
        }
    }
}
