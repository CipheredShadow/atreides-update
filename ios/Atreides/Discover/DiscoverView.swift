import SwiftUI
import UniformTypeIdentifiers

struct DiscoverView: View {
    @EnvironmentObject private var library: LibraryStore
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
                            Text("Books on this device").font(.headline)
                            Text("Choose EPUB and PDF files").font(.subheadline).foregroundStyle(Palette.secondaryText)
                        }
                        Spacer()
                        if isAdding { ProgressView() }
                    }
                    .card()
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical)
        }
        .contentMargin()
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.epub, .pdf], allowsMultipleSelection: true) { result in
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
