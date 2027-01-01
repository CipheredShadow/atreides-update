import Foundation

/// Turns a place in a book, as a section and how far down it is, into progress through the whole book and back, so a
/// place survives changes to the size of the text and of the screen. Counted as on Android.
struct TextProgress {
    struct Place: Equatable {
        var section: Int
        var fraction: Double
    }

    static let maximum = 10_000

    private let starts: [Int]

    init(sectionSizes: [Int]) {
        let total = max(sectionSizes.reduce(0, +), 1)
        var sum = 0
        starts = sectionSizes.map { size in
            defer { sum += size }
            return sum * Self.maximum / total
        }
    }

    func progress(at place: Place) -> Int {
        guard starts.indices.contains(place.section) else { return 0 }
        let start = starts[place.section]
        let end = starts.indices.contains(place.section + 1) ? starts[place.section + 1] : nil
        let length = (end ?? Self.maximum) - start
        let progress = start + Int((Double(length) * min(max(place.fraction, 0), 1)).rounded())
        // The end of a section is not yet the start of the next one, or reopening the book would skip ahead
        return end.map { min(progress, max(start, $0 - 1)) } ?? progress
    }

    func place(at progress: Int) -> Place {
        let section = starts.lastIndex { $0 <= progress } ?? 0
        guard starts.indices.contains(section) else { return Place(section: 0, fraction: 0) }
        let end = starts.indices.contains(section + 1) ? starts[section + 1] : Self.maximum
        let length = end - starts[section]
        guard length > 0 else { return Place(section: section, fraction: 0) }
        return Place(section: section, fraction: min(max(Double(progress - starts[section]) / Double(length), 0), 1))
    }
}

/// What the parts of a book are called. A chapter is often split over several of them, and only the first has a title.
enum TextContents {
    static func names(of titles: [String?]) -> [String] {
        if titles.allSatisfy({ $0 == nil }) { return titles.indices.map { "Section \($0 + 1)" } }
        var chapter = "Start"
        return titles.map { title in
            chapter = title ?? chapter
            return chapter
        }
    }

    /// The parts to list, which are those where another chapter begins.
    static func entries(of names: [String]) -> [(section: Int, name: String)] {
        names.enumerated().filter { $0.offset == 0 || $0.element != names[$0.offset - 1] }.map { ($0.offset, $0.element) }
    }
}
