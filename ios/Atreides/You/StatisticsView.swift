import SwiftUI

struct StatisticsView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var tracking: TrackStore
    @AppStorage("goal_books") private var goal = 12
    @State private var chapters = (total: 0, read: 0, downloaded: 0)
    @State private var tracked = (titles: 0, score: 0.0)

    private var finished: Int { library.finishedBooks(in: Calendar.current.component(.year, from: Date())) }

    var body: some View {
        List {
            Section("Days you read") {
                ReadingCalendar(activity: library.activity)
                LabeledContent("Days in a row", value: "\(library.activity.streak())")
                LabeledContent("Longest run", value: "\(library.activity.longestStreak)")
            }
            .listRowBackground(Palette.card)
            Section {
                Text("\(finished) of \(goal) books").font(.sectionTitle)
                ProgressView(value: Double(min(finished, goal)), total: Double(goal))
                Stepper("Goal for this year: \(goal)", value: $goal, in: 1...100)
            } header: {
                Text("Books this year")
            }
            .listRowBackground(Palette.card)
            if !times.isEmpty {
                Section("Time by type") {
                    ForEach(times, id: \.type) { time in
                        VStack(alignment: .leading) {
                            LabeledContent(time.type.title, value: Self.text(time.seconds))
                            ProgressView(value: Double(time.seconds), total: Double(times.map(\.seconds).max() ?? 1)).accessibilityHidden(true)
                        }
                    }
                }
                .listRowBackground(Palette.card)
            }
            Section("Overview") {
                LabeledContent("In your library", value: "\(library.items.count)")
                LabeledContent("Started", value: "\(library.items.filter { $0.openedAt != nil || $0.readCount > 0 }.count)")
                LabeledContent("Finished", value: "\(library.items.filter(\.isFinished).count)")
                LabeledContent("Time read", value: Self.text(library.activity.totalMinutes * 60))
                LabeledContent("Highlights", value: "\(library.highlights.count)")
            }
            .listRowBackground(Palette.card)
            Section("Chapters") {
                LabeledContent("All", value: "\(chapters.total)")
                LabeledContent("Read", value: "\(chapters.read)")
                LabeledContent("Downloaded", value: "\(chapters.downloaded)")
            }
            .listRowBackground(Palette.card)
            Section("Trackers") {
                LabeledContent("Logged in", value: "\(tracking.accounts.count)")
                LabeledContent("Tracked titles", value: "\(tracked.titles)")
                LabeledContent("Average rating", value: rating)
            }
            .listRowBackground(Palette.card)
        }
        .settingsLook("Statistics")
        .onAppear(perform: count)
    }

    private var rating: String {
        let rated = library.items.compactMap(\.halfStars)
        return rated.isEmpty ? "None" : "\((Double(rated.reduce(0, +)) / Double(rated.count) / 2).formatted(.number.precision(.fractionLength(1)))) of 5 stars"
    }

    private var times: [(type: ContentType, seconds: Int)] {
        let byType = library.activity.secondsByItem.reduce(into: [ContentType: Int]()) { result, time in
            if let type = library.item(time.key)?.type { result[type, default: 0] += time.value }
        }
        return ContentType.allCases.compactMap { type in byType[type].map { (type, $0) } }
    }

    static func text(_ seconds: Int) -> String { seconds >= 3600 ? "\(seconds / 3600) h \(seconds / 60 % 60) min" : "\(seconds / 60) min" }

    private func count() {
        library.attempt {
            let row = try library.database.database.rows("""
            SELECT count(*) AS total, sum(read) AS read, sum(downloaded) AS downloaded FROM chapter JOIN manga ON manga.id = manga_id WHERE favorite_at IS NOT NULL
            """).first
            chapters = (row?.int("total") ?? 0, row?.int("read") ?? 0, row?.int("downloaded") ?? 0)
            tracked.titles = try library.database.database.rows("SELECT count(DISTINCT manga_id) AS total FROM manga_track").first?.int("total") ?? 0
        }
    }
}

extension LibraryStore {
    func finishedBooks(in year: Int) -> Int {
        items.filter { item in item.type == .book && item.isFinished && item.openedAt.map { Calendar.current.component(.year, from: $0) } == year }.count
    }
}

/// The last weeks as a grid, a column for each week.
private struct ReadingCalendar: View {
    let activity: ReadingActivity
    private let weeks = 16

    private func day(_ week: Int, _ weekday: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: weekday - (weeks - 1 - week) * 7, to: activity.week()[0]) ?? Date()
    }

    private func color(_ date: Date) -> Color {
        if date > Date() { return .clear }
        switch activity.minutes(on: date) {
        case 0: return Palette.outline.opacity(0.4)
        case ..<15: return Palette.primary.opacity(0.4)
        case ..<45: return Palette.primary.opacity(0.7)
        default: return Palette.primary
        }
    }

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<weeks, id: \.self) { week in
                VStack(spacing: 3) {
                    ForEach(0..<7, id: \.self) { weekday in
                        RoundedRectangle(cornerRadius: 3).fill(color(day(week, weekday))).aspectRatio(1, contentMode: .fit)
                    }
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("The last \(weeks) weeks")
        .accessibilityValue("\((0..<weeks * 7).filter { activity.isReadingDay(day($0 / 7, $0 % 7)) }.count) days with reading")
    }
}
