import SwiftUI

struct TodayView: View {
    @EnvironmentObject private var library: LibraryStore
    let openDiscover: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let item = library.reading.first {
                    continueReading(item)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("What will you read first?").font(.sectionTitle)
                        Text("Add an EPUB or PDF from your phone.").foregroundStyle(Palette.secondaryText)
                        Button("Add books", action: openDiscover).buttonStyle(PrimaryButton())
                    }
                    .card()
                }
                HStack(spacing: 12) {
                    figure("\(library.minutes(on: Date()))", "minutes today")
                    figure("\(library.streak)", library.streak == 1 ? "day in a row" : "days in a row")
                }
                if library.reading.count > 1 {
                    Text("Also reading").font(.sectionTitle)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(library.reading.dropFirst()) { item in
                                Button { library.open(item) } label: {
                                    VStack(alignment: .leading) {
                                        CoverView(item: item)
                                        Text(item.title).font(.subheadline).lineLimit(2).multilineTextAlignment(.leading)
                                    }
                                    .frame(width: 104)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                if let highlight = library.highlights.last {
                    Text("From your notebook").font(.sectionTitle)
                    HighlightRow(highlight: highlight).card()
                }
            }
            .padding(.vertical)
        }
        .contentMargin()
    }

    private func continueReading(_ item: LibraryItem) -> some View {
        HStack(alignment: .top, spacing: 16) {
            CoverView(item: item).frame(width: 110)
            VStack(alignment: .leading, spacing: 8) {
                Text(item.title).font(.sectionTitle).lineLimit(3)
                if let author = item.author { Text(author).font(.subheadline).foregroundStyle(Palette.secondaryText).lineLimit(1) }
                ProgressView(value: Double(item.progress), total: Double(TextProgress.maximum))
                Text("\(item.percent)% read").font(.caption).foregroundStyle(Palette.secondaryText)
                Button("Continue") { library.open(item) }.buttonStyle(PrimaryButton())
            }
        }
        .card()
    }

    private func figure(_ value: String, _ name: String) -> some View {
        VStack(alignment: .leading) {
            Text(value).font(.pageTitle)
            Text(name).font(.caption).foregroundStyle(Palette.secondaryText)
        }
        .card()
        .accessibilityElement(children: .combine)
    }
}
