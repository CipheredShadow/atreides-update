import Foundation
import SwiftSoup
import SwiftUI

/// A place where a book has the words that were looked for.
struct TextMatch: Identifiable, Equatable {
    let section: Int
    /// In characters of the text of the section as the page counts them, like `end`.
    let start: Int
    let end: Int
    let before: String
    let words: String
    let after: String
    var id: String { "\(section)-\(start)" }
}

enum TextSearch {
    /// The text of `html` as the page counts it, which has all of its white space.
    static func text(of html: String) -> String {
        guard let body = try? SwiftSoup.parseBodyFragment(html).body() else { return "" }
        var text = ""
        func add(_ node: Node) {
            if let node = node as? TextNode { text += node.getWholeText() }
            node.getChildNodes().forEach(add)
        }
        add(body)
        return text
    }

    /// Nil when there is nothing to look for. Line breaks and the shape of quotes make no difference.
    static func pattern(_ query: String) -> NSRegularExpression? {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return nil }
        let pattern = words.map { NSRegularExpression.escapedPattern(for: String($0)).replacingOccurrences(of: "['’]", with: "['’]", options: .regularExpression) }
        return try? NSRegularExpression(pattern: pattern.joined(separator: #"\s+"#), options: .caseInsensitive)
    }

    static func find(_ section: Int, _ text: String, _ pattern: NSRegularExpression, limit: Int) -> [TextMatch] {
        let all = text as NSString
        func plain(_ range: NSRange) -> String { all.substring(with: range).replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression) }
        return pattern.matches(in: text, range: NSRange(location: 0, length: all.length)).prefix(limit).map { match in
            let (start, end) = (match.range.location, match.range.location + match.range.length)
            let (first, last) = (all.rangeOfComposedCharacterSequence(at: max(0, start - 40)).location, min(all.length, end + 90))
            return TextMatch(
                section: section, start: start, end: end, before: start == 0 ? "" : plain(NSRange(location: first, length: start - first)),
                words: plain(match.range), after: plain(NSRange(location: end, length: last - end))
            )
        }
    }

    static func minutesToRead(_ text: String) -> Double {
        let ideographs = text.unicodeScalars.filter { $0.properties.isIdeographic || (0x3040...0x30FF).contains($0.value) }.count
        return Double(ideographs) / 450 + Double(text.unicodeScalars.count - ideographs) / 1200
    }
}

struct TextSearchView: View {
    @ObservedObject var model: TextReaderModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var matches: [TextMatch] = []
    @State private var isSearching = false
    @State private var asked = ""

    var body: some View {
        NavigationStack {
            List {
                if isSearching { ProgressView() }
                if !asked.isEmpty, !isSearching, matches.isEmpty { Text("Nothing found") }
                ForEach(matches) { match in
                    Button {
                        model.show(match)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            if model.names.indices.contains(match.section) { Text(model.names[match.section]).font(.caption).foregroundStyle(Palette.secondaryText) }
                            Text("\(match.before)\(Text(match.words).bold().foregroundColor(Palette.primary))\(match.after)")
                        }
                    }
                    .foregroundStyle(Palette.text)
                }
            }
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
            .onSubmit(of: .search) {
                isSearching = true
                Task {
                    matches = await model.search(query)
                    asked = query
                    isSearching = false
                }
            }
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
