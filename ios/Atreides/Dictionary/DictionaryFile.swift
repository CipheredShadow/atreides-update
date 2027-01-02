import Foundation

enum PartOfSpeech: Character {
    case noun = "n", verb = "v", adjective = "a", adverb = "r"
    case other = "?"

    init(code: Substring) {
        self = code.first.flatMap(PartOfSpeech.init(rawValue:)) ?? .other
    }

    var hasForms: Bool { self != .other }
}

struct DictionaryEntry: Hashable {
    struct Meaning: Hashable {
        let definition: String
        let examples: [String]
        let synonyms: [String]
    }

    let word: String
    /// As the file has it, since it knows more kinds than those that have forms.
    let code: String
    let pronunciation: String?
    let meanings: [Meaning]

    var partOfSpeech: PartOfSpeech { PartOfSpeech(code: code[...]) }
}

struct BaseForm: Hashable {
    let word: String
    let partOfSpeech: PartOfSpeech
}

/// Reads the file that `data/dictionary/build_dictionary.py` builds, as `DictionaryFile.kt` does.
///
/// It holds lines in the order of their keys, compressed in blocks. In front of them is the first key and the size of
/// each block. A line is either an entry (key, word, part of speech, pronunciation and meanings) or lists what an
/// irregular form comes from (key, nothing, and base forms).
final class DictionaryFile {
    private struct Block {
        let firstKey: String
        let range: Range<Int>
    }

    private let data: Data
    private let blocks: [Block]

    init(url: URL) throws {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        var position = 0
        func read(_ size: Int) -> Data {
            defer { position += size }
            return data.subdata(in: position..<position + size)
        }
        func readInteger(_ size: Int) -> Int { read(size).reduce(0) { $0 << 8 | Int($1) } }

        let count = readInteger(4)
        let indexSize = readInteger(4)
        var offset = 8 + indexSize
        blocks = (0..<count).map { _ in
            let key = String(decoding: read(readInteger(2)), as: UTF8.self)
            let size = readInteger(4)
            defer { offset += size }
            return Block(firstKey: key, range: offset..<offset + size)
        }
        self.data = data
    }

    func entries(_ word: String) -> [DictionaryEntry] {
        lines(of: word).filter { !$0[1].isEmpty }.map { fields in
            DictionaryEntry(
                word: String(fields[1]),
                code: String(fields[2]),
                pronunciation: fields[3].isEmpty ? nil : String(fields[3]),
                meanings: fields.dropFirst(Self.meaningsAt).map { field in
                    let parts = field.parts(by: Self.part)
                    return .init(definition: String(parts[0]), examples: Self.items(parts[1]), synonyms: Self.items(parts[2]))
                }
            )
        }
    }

    func irregularBases(_ word: String) -> [BaseForm] {
        lines(of: word).filter { $0[1].isEmpty }.flatMap { fields in
            fields.dropFirst(2).map { field in
                let parts = field.parts(by: Self.part)
                return BaseForm(word: String(parts[1]), partOfSpeech: PartOfSpeech(code: parts[0]))
            }
        }
    }

    /// Words in the order of the dictionary, each once.
    func words(startingWith prefix: String, limit: Int) -> [String] {
        let key = Self.key(of: prefix)
        guard !key.isEmpty else { return [] }
        var found: [String] = []
        forEachLine(from: key) { line in
            guard line.hasPrefix(key) else { return false }
            let word = String(line.parts(by: Self.field)[1])
            if !word.isEmpty, !found.contains(word) { found.append(word) }
            return found.count < limit
        }
        return found
    }

    private func lines(of word: String) -> [[Substring]] {
        let key = Self.key(of: word)
        var found: [[Substring]] = []
        forEachLine(from: key) { line in
            let fields = line.parts(by: Self.field)
            guard fields[0] == key[...] else { return false }
            found.append(fields)
            return true
        }
        return found
    }

    private func forEachLine(from key: String, _ body: (Substring) -> Bool) {
        // The last block that starts before the key may hold it, or the first one that starts with it
        let next = blocks.partitionIndex { !$0.firstKey.utf8.lexicographicallyPrecedes(key.utf8) }
        let first = next < blocks.count && blocks[next].firstKey == key ? next : max(next - 1, 0)
        for block in blocks[first...] {
            guard let text = try? (data.subdata(in: block.range) as NSData).decompressed(using: .zlib) else { return }
            for line in String(decoding: text as Data, as: UTF8.self).split(separator: "\n") {
                let lineKey = line.prefix { $0 != Self.field }
                if lineKey.utf8.lexicographicallyPrecedes(key.utf8) { continue }
                if !body(line) { return }
            }
        }
    }

    private static let field: Character = "\t"
    private static let part: Character = "\u{1F}"
    private static let item: Character = "\u{1E}"
    private static let meaningsAt = 4

    private static func items(_ text: Substring) -> [String] {
        text.isEmpty ? [] : text.parts(by: item).map(String.init)
    }

    /// Has to be the same as in the script.
    private static func key(of word: String) -> String {
        let letters = word.lowercased().replacingOccurrences(of: "’", with: "'").decomposedStringWithCanonicalMapping
        return String(String.UnicodeScalarView(letters.unicodeScalars.filter { $0.properties.generalCategory != .nonspacingMark }))
    }
}

extension Substring {
    func parts(by separator: Character) -> [Substring] { split(separator: separator, omittingEmptySubsequences: false) }
}

private extension Array {
    /// Where the elements begin that `isAfter` holds for, when all of them are at the end.
    func partitionIndex(_ isAfter: (Element) -> Bool) -> Int {
        var low = 0
        var high = count
        while low < high {
            let middle = (low + high) / 2
            if isAfter(self[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}
