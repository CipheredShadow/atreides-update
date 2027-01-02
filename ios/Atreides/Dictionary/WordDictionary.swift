import Foundation

enum WordForms {
    /// The word or phrase as it was selected in a book, without what surrounds it there.
    static func term(in text: String) -> String {
        let words = text
            .replacingOccurrences(of: "\u{AD}", with: "")
            .replacingOccurrences(of: "\u{200B}", with: "")
            .replacingOccurrences(of: "’", with: "'")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        return words.trimmingCharacters(in: .alphanumerics.inverted)
    }

    /// What the word may be a regular form of. Not all of them are words. The endings are those of WordNet's Morphy.
    static func regularBases(_ word: String) -> [BaseForm] {
        let word = word.lowercased()
        // "pass" isn't more than one "pas"
        if word.hasSuffix("ss") { return [] }
        return endings.flatMap { kind, endings in
            endings
                .filter { word.count > $0.0.count + 1 && word.hasSuffix($0.0) }
                .map { BaseForm(word: word.dropLast($0.0.count) + $0.1, partOfSpeech: kind) }
        }
    }

    private static let endings: [(PartOfSpeech, [(String, String)])] = [
        (.noun, [
            ("s", ""), ("ses", "s"), ("ves", "f"), ("xes", "x"), ("zes", "z"), ("ches", "ch"), ("shes", "sh"),
            ("men", "man"), ("ies", "y"),
        ]),
        (.verb, [("s", ""), ("ies", "y"), ("es", "e"), ("es", ""), ("ed", "e"), ("ed", ""), ("ing", "e"), ("ing", "")]),
        (.adjective, [("er", ""), ("est", ""), ("er", "e"), ("est", "e")]),
    ]
}

struct WordDictionary {
    static let shared: WordDictionary? = Bundle.main.url(forResource: "dictionary", withExtension: "dat")
        .flatMap { try? DictionaryFile(url: $0) }
        .map(WordDictionary.init)

    let file: DictionaryFile

    /// What the word or phrase means, and after it what the words it is a form of mean.
    func lookUp(_ text: String) -> [DictionaryEntry] {
        let term = WordForms.term(in: text)
        guard !term.isEmpty, term.count <= 80 else { return [] }
        let found = find(term)
        return found.isEmpty && term.hasSuffix("'s") ? find(String(term.dropLast(2))) : found
    }

    private func find(_ term: String) -> [DictionaryEntry] {
        // "Turkey" and "turkey" are both found, and the one that was written is meant
        let entries = file.entries(term)
        let own = entries.filter { $0.word == term } + entries.filter { $0.word != term }
        let irregular = file.irregularBases(term)
        // "his" isn't more than one "hi"
        let regular = own.contains { !$0.partOfSpeech.hasForms } ? [] : WordForms.regularBases(term)
        let bases = irregular + regular.filter { base in !irregular.contains { $0.partOfSpeech == base.partOfSpeech } }
        let ofBases = bases.flatMap { base in file.entries(base.word).filter { $0.partOfSpeech == base.partOfSpeech } }
        var seen = Set<DictionaryEntry>()
        return (own + ofBases).filter { seen.insert($0).inserted }
    }
}
