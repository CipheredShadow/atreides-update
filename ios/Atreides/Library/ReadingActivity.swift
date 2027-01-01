import Foundation

/// How much was read on each day, as it is counted on Android.
struct ReadingActivity: Equatable {
    /// Opening a chapter by mistake is not a day of reading.
    static let secondsForADay = 60

    private(set) var secondsByDay: [Date: Int] = [:]
    private(set) var secondsByItem: [Int64: Int] = [:]
    private var calendar = Calendar.current

    init(sessions: [ReadingSession] = [], calendar: Calendar = .current) {
        self.calendar = calendar
        sessions.forEach { add($0) }
    }

    mutating func add(_ session: ReadingSession) {
        secondsByDay[calendar.startOfDay(for: session.readAt), default: 0] += session.seconds
        if let item = session.itemId { secondsByItem[item, default: 0] += session.seconds }
    }

    func seconds(on date: Date) -> Int { secondsByDay[calendar.startOfDay(for: date)] ?? 0 }
    func minutes(on date: Date) -> Int { seconds(on: date) / 60 }
    var totalMinutes: Int { secondsByDay.values.reduce(0, +) / 60 }

    func isReadingDay(_ date: Date) -> Bool { seconds(on: date) >= Self.secondsForADay }

    /// Days in a row with reading, which today doesn't break while it isn't over.
    func streak(today: Date = Date()) -> Int { streak(endingOn: isReadingDay(today) ? today : day(-1, from: today)) }

    var longestStreak: Int {
        secondsByDay.keys.filter { isReadingDay($0) && !isReadingDay(day(1, from: $0)) }.map(streak(endingOn:)).max() ?? 0
    }

    /// The seven days of the week that `today` is in.
    func week(of today: Date = Date()) -> [Date] {
        let start = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? calendar.startOfDay(for: today)
        return (0..<7).map { day($0, from: start) }
    }

    private func streak(endingOn last: Date) -> Int {
        var date = last
        var days = 0
        while isReadingDay(date) {
            days += 1
            date = day(-1, from: date)
        }
        return days
    }

    private func day(_ days: Int, from date: Date) -> Date { calendar.date(byAdding: .day, value: days, to: date) ?? date }
}
