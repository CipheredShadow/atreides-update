import SwiftUI

struct TodayView: View {
    @EnvironmentObject private var library: LibraryStore
    @AppStorage("goal_minutes") private var goal = 20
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
                today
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

    private var today: some View {
        let minutes = library.activity.minutes(on: Date())
        let streak = library.activity.streak()
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading) {
                    Text("\(minutes) of \(goal) min").font(.sectionTitle)
                    Text(streak == 1 ? "1 day in a row" : "\(streak) days in a row").font(.subheadline).foregroundStyle(Palette.secondaryText)
                }
                Spacer()
                Menu("Goal") { Picker("Minutes a day", selection: $goal) { ForEach([5, 10, 15, 20, 30, 45, 60, 90, 120], id: \.self) { Text("\($0) minutes a day") } } }
            }
            ProgressView(value: Double(min(minutes, goal)), total: Double(goal)).accessibilityHidden(true)
            HStack {
                ForEach(library.activity.week(), id: \.self) { day in
                    let isRead = library.activity.isReadingDay(day)
                    VStack(spacing: 4) {
                        Image(systemName: isRead ? "checkmark.circle.fill" : "circle").foregroundStyle(isRead ? Palette.primary : Palette.outline)
                        Text(day.formatted(.dateTime.weekday(.narrow))).font(.caption2).foregroundStyle(Palette.secondaryText)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement()
                    .accessibilityLabel("\(day.formatted(.dateTime.weekday(.wide))), \(isRead ? "read" : "not read")")
                }
            }
        }
        .card()
    }

    private func continueReading(_ item: LibraryItem) -> some View {
        HStack(alignment: .top, spacing: 16) {
            CoverView(item: item).frame(width: 110)
            VStack(alignment: .leading, spacing: 8) {
                Text(item.title).font(.sectionTitle).lineLimit(3)
                if let author = item.author { Text(author).font(.subheadline).foregroundStyle(Palette.secondaryText).lineLimit(1) }
                ProgressView(value: Double(item.percent), total: 100)
                Text(item.progressText).font(.caption).foregroundStyle(Palette.secondaryText)
                Button("Continue") { library.open(item) }.buttonStyle(PrimaryButton())
            }
        }
        .card()
    }
}
