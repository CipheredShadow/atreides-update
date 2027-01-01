import Foundation

/// Recognizes the number of chapters from their names, by the rules of `ChapterRecognition.kt` that novels need.
enum ChapterNumbers {
    /// - Parameter chapters: names, with the number where the source gave one.
    static func recognize(_ chapters: [(name: String, number: Double?)], title: String) -> [Double?] {
        let names = chapters.map { $0.name.lowercased().replacingOccurrences(of: title.lowercased(), with: "") }
        let shared = sharedNumbers(names)
        return zip(chapters, names).map { chapter, name in
            if let number = chapter.number, number > -1 { return number }
            return number(in: name, withoutFirst: shared[name] ?? 0)
        }
    }

    private static let anyNumber = try! NSRegularExpression(pattern: #"[0-9]+(?:\.[0-9]+)?"#)
    private static let volume = #"\b(?:(?:vol(?:ume)?|season|book)[^a-z0-9]? *|[vs]\.?)[0-9]+(?:\.[0-9]+)?\b"#
    private static let prefixed = try! NSRegularExpression(pattern: #"\b(?:chapter|chap|ch|episode|ep)[.:\- ]*([0-9]+(?:\.[0-9]+)?)"#)
    private static let part = try! NSRegularExpression(pattern: #"\bpart\.? *([0-9]+)\b"#)

    private static func number(in name: String, withoutFirst skipped: Int) -> Double? {
        let text = name.replacingOccurrences(of: volume, with: " ", options: .regularExpression)
        let range = NSRange(text.startIndex..., in: text)
        func value(_ range: NSRange) -> Double? { Range(range, in: text).flatMap { Double(text[$0]) } }

        let found: Double?
        if let match = prefixed.firstMatch(in: text, range: range) {
            found = value(match.range(at: 1))
        } else {
            let numbers = anyNumber.matches(in: text, range: range)
            found = numbers.dropFirst(numbers.count > skipped ? skipped : 0).first.flatMap { value($0.range) }
        }
        // The second part of chapter 5 comes after the first one
        guard let found, let match = part.firstMatch(in: text, range: range), let part = value(match.range(at: 1)) else { return found }
        return found == found.rounded() && part < 10 && !text.hasPrefix("part") ? found + part / 10 : found
    }

    /// How many numbers at the start of a name are the same in at least three names that only differ in their numbers,
    /// such as the 2 in "Group 2 385".
    private static func sharedNumbers(_ names: [String]) -> [String: Int] {
        var groups: [String: [(name: String, numbers: [String])]] = [:]
        for name in names {
            let range = NSRange(name.startIndex..., in: name)
            let numbers = anyNumber.matches(in: name, range: range).compactMap { Range($0.range, in: name).map { String(name[$0]) } }
            groups[anyNumber.stringByReplacingMatches(in: name, range: range, withTemplate: "#"), default: []].append((name, numbers))
        }
        var result: [String: Int] = [:]
        for group in groups.values where group.count >= 3 {
            let first = group[0].numbers
            let count = first.indices.prefix { slot in group.allSatisfy { $0.numbers[slot] == first[slot] } }.count
            // Something has to be left to tell the chapters apart
            if count > 0, count < first.count { for member in group { result[member.name] = count } }
        }
        return result
    }
}
