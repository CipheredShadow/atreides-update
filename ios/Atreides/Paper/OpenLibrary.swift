import Foundation

/// The public book catalogue of the Internet Archive, https://openlibrary.org/developers/api.
struct OpenLibrary: Sendable {
    struct Page: Decodable, Sendable {
        var numFound = 0
        var docs: [Book] = []
    }

    struct Book: Decodable, Sendable {
        var key: String
        var title: String
        var author_name: [String]?
        var cover_i: Int64?
        var number_of_pages_median: Int?
        var subject: [String]?
        var isbn: [String]?

        /// Subjects are typed in by hand and by libraries, so most of them are of no use to a reader.
        var genres: [String] {
            var seen = Set<String>()
            let usable = (subject ?? []).filter { $0.count <= 28 && !$0.contains { "/:,()=.".contains($0) } }
                .map { $0.trimmingCharacters(in: .whitespaces) }.map { $0.prefix(1).uppercased() + $0.dropFirst() }
            return Array(usable.filter { seen.insert($0.lowercased()).inserted }.prefix(8))
        }

        var item: LibraryItem {
            var item = LibraryItem(sourceId: SourceId.paper, url: key, title: title)
            item.author = author_name.map { $0.prefix(3).joined(separator: ", ") }
            item.cover = cover_i.flatMap { $0 > 0 ? "https://covers.openlibrary.org/b/id/\($0)-L.jpg" : nil }
            item.genres = genres
            item.status = 2
            item.type = .book
            item.link = OpenLibrary.site + key
            item.pageCount = number_of_pages_median
            return item
        }
    }

    static let site = "https://openlibrary.org"
    static let pageSize = 30
    private static let fields = "key,title,author_name,cover_i,number_of_pages_median,subject"
    static let subjects = [
        ("Self-help", "self-help"), ("Habits", "habit"), ("Psychology", "psychology"), ("Business", "business"), ("Money", "personal finance"),
        ("Philosophy", "philosophy"), ("Biography", "biography"), ("History", "history"), ("Science", "science"), ("Health", "health"),
        ("Fiction", "fiction"), ("Fantasy", "fantasy"), ("Science fiction", "science fiction"), ("Mystery", "mystery"), ("Romance", "romance"),
    ]

    var get: @Sendable (URL) async throws -> Data = { try await Web.data(from: $0) }

    private func ask(_ query: [String: String]) async throws -> Page {
        var address = URLComponents(string: "\(Self.site)/search.json")!
        address.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return try JSONDecoder().decode(Page.self, from: try await get(address.url!))
    }

    func search(_ text: String, subject: String?, page: Int) async throws -> Page {
        let terms = [Self.query(text), subject.map { "subject:\"\($0)\"" }].compactMap { $0 }.joined(separator: " ")
        var query = ["q": terms, "fields": Self.fields, "limit": "\(Self.pageSize)", "page": "\(page)"]
        // What people keep on their shelves, since a subject on its own has no best match
        if text.isBlank { query["sort"] = "readinglog" }
        return try await ask(query)
    }

    /// The books that have an edition with one of `isbns`, by that number.
    func find(_ isbns: [String]) async throws -> [String: Book] {
        guard !isbns.isEmpty else { return [:] }
        let found = try await ask(["q": "isbn:(\(isbns.joined(separator: " OR ")))", "fields": "\(Self.fields),isbn", "limit": "100"])
        // Some books are in it twice, and the one with more editions is the one people keep up
        let books = found.docs.sorted { ($0.isbn?.count ?? 0) > ($1.isbn?.count ?? 0) }
        return isbns.reduce(into: [:]) { result, isbn in result[isbn] = books.first { $0.isbn?.contains(isbn) == true } }
    }

    func summary(of key: String) async throws -> String? {
        let work = try JSONDecoder().decode(JSON.self, from: try await get(URL(string: "\(Self.site)\(key).json")!))
        let text = work["description"]?.string ?? work["description"]?["value"]?.string
        // What follows this line are links to other editions
        return text?.components(separatedBy: "\n----------").first?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A number from the back of a book finds that book. Characters with a meaning in a search are left out.
    static func query(_ text: String) -> String? {
        let isbn = text.filter { $0 != "-" && $0 != " " }.uppercased()
        if isbn.range(of: #"^(97[89])?\d{9}[\dX]$"#, options: .regularExpression) != nil { return "isbn:\(isbn)" }
        let words = text.replacingOccurrences(of: #"[^\p{L}\p{M}\p{N}'’]+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        return words.isEmpty ? nil : words
    }
}

/// Tells whether two places mean the same book, though they write its title and its author in their own way.
struct BookKey {
    private let title: String
    private let surname: String?

    init(_ title: String, _ author: String?) {
        let letters = Self.withoutAdditions(title).lowercased().filter { $0.isLetter || $0.isNumber }
        // A title of only signs is still a title
        self.title = letters.isEmpty ? title : letters
        let first = author?.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) }
        surname = first?.split(separator: " ").last.map { $0.lowercased() }
    }

    func isSameBook(_ other: BookKey) -> Bool { title == other.title && (surname == nil || other.surname == nil || surname == other.surname) }

    /// Without the subtitle, and the series that Goodreads adds, as in "Mort (Discworld, #4)".
    static func withoutAdditions(_ title: String) -> String {
        [" (", ": "].reduce(title) { $0.components(separatedBy: $1)[0] }
    }
}

/// A book from the list that Goodreads or StoryGraph exports.
struct ListedBook: Equatable {
    enum Shelf { case toRead, reading, read }

    var title: String
    var author: String?
    var isbn: String?
    var pages: Int?
    var shelf = Shelf.toRead
    var readOn: Date?
    /// Out of 5, with the quarters that StoryGraph has.
    var stars: Double?
    var review: String?

    /// - Returns: nil if it isn't a list from either of them.
    static func list(_ text: String) -> [ListedBook]? {
        let rows = rows(text.replacingOccurrences(of: "\u{FEFF}", with: ""))
        guard let names = rows.first else { return nil }
        let columns = Dictionary(names.enumerated().map { ($1.trimmingCharacters(in: .whitespaces), $0) }, uniquingKeysWith: { first, _ in first })
        let isGoodreads = columns["Exclusive Shelf"] != nil
        guard isGoodreads || columns["Read Status"] != nil else { return nil }
        return rows.dropFirst().compactMap { row in
            func cell(_ name: String) -> String? {
                guard let index = columns[name], row.indices.contains(index) else { return nil }
                let text = row[index].trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? nil : text
            }
            guard let title = cell("Title") else { return nil }
            let stars = cell(isGoodreads ? "My Rating" : "Star Rating").flatMap(Double.init).flatMap { $0 > 0 ? $0 : nil }
            return ListedBook(
                title: title,
                author: cell(isGoodreads ? "Author" : "Authors")?.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression),
                isbn: isGoodreads ? isbn(cell("ISBN13")) ?? isbn(cell("ISBN")) : isbn(cell("ISBN/UID")),
                pages: cell("Number of Pages").flatMap { Int($0) }.flatMap { $0 > 0 ? $0 : nil },
                shelf: shelf(cell(isGoodreads ? "Exclusive Shelf" : "Read Status")),
                readOn: cell(isGoodreads ? "Date Read" : "Last Date Read").flatMap(date), stars: stars,
                review: cell(isGoodreads ? "My Review" : "Review").flatMap(withoutHtml)
            )
        }
    }

    private static func shelf(_ name: String?) -> Shelf { name == "read" ? .read : name == "currently-reading" ? .reading : .toRead }

    /// Goodreads writes it as a formula, ="0735211299", to keep the zeros at its start in a spreadsheet.
    private static func isbn(_ text: String?) -> String? {
        let number = (text ?? "").uppercased().filter { ("0"..."9").contains($0) || $0 == "X" }
        return [10, 13].contains(number.count) ? number : nil
    }

    private static func date(_ text: String) -> Date? {
        let parts = text.split { "/-".contains($0) }.compactMap { Int($0) }
        guard parts.count == 3, parts[0] > 999 else { return nil }
        let day = DateComponents(calendar: .current, year: parts[0], month: parts[1], day: parts[2], hour: 12)
        return day.isValidDate ? day.date : nil
    }

    private static func withoutHtml(_ text: String) -> String? {
        let plain = text.replacingOccurrences(of: #"(?i)<br\s*/?>"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"</?[a-zA-Z][^>]*>"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        return plain.isEmpty ? nil : plain
    }

    /// Cells can hold commas, line breaks and doubled quotes between quotes.
    private static func rows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var cell = String.UnicodeScalarView()
        var isQuoted = false
        func endRow() {
            row.append(String(cell))
            cell.removeAll()
            if row.contains(where: { !$0.isBlank }) { rows.append(row) }
            row = []
        }
        let all = Array(text.unicodeScalars)
        var index = 0
        while index < all.count {
            let char = all[index]
            if isQuoted, char == "\"", index + 1 < all.count, all[index + 1] == "\"" {
                cell.append("\"")
                index += 1
            } else if char == "\"" { isQuoted.toggle() } else if isQuoted { cell.append(char) } else if char == "," {
                row.append(String(cell))
                cell.removeAll()
            } else if char == "\n" { endRow() } else if char != "\r" { cell.append(char) }
            index += 1
        }
        endRow()
        return rows
    }
}
