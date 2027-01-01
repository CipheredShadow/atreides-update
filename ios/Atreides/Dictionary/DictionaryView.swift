import AVFoundation
import SwiftUI

struct DictionaryView: View {
    @State private var word: String
    @State private var entries: [DictionaryEntry] = []
    @State private var suggestions: [String] = []
    private static let voice = AVSpeechSynthesizer()

    init(word: String = "") { _word = State(initialValue: word) }

    var body: some View {
        List {
            if word.isBlank { Text("Type a word to see what it means.").foregroundStyle(Palette.secondaryText) }
            ForEach(entries, id: \.self) { entry in
                Section {
                    ForEach(Array(entry.meanings.enumerated()), id: \.offset) { index, meaning in
                        VStack(alignment: .leading, spacing: 6) {
                            Text("\(index + 1). \(meaning.definition)")
                            ForEach(meaning.examples, id: \.self) { Text("“\($0)”").italic().foregroundStyle(Palette.secondaryText) }
                            if !meaning.synonyms.isEmpty {
                                Text("Similar: \(meaning.synonyms.joined(separator: ", "))").font(.footnote).foregroundStyle(Palette.primary)
                            }
                        }
                    }
                } header: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(entry.word).font(.sectionTitle).foregroundStyle(Palette.text)
                            Text([entry.kindName, entry.pronunciation].compactMap { $0 }.joined(separator: " · "))
                        }
                        Spacer()
                        Button { Self.voice.speak(AVSpeechUtterance(string: entry.word)) } label: { Image(systemName: "speaker.wave.2") }
                            .accessibilityLabel("Hear \(entry.word)")
                    }
                    .textCase(nil)
                }
                .listRowBackground(Palette.card)
            }
            if entries.isEmpty, !word.isBlank {
                if suggestions.isEmpty { Text("No meaning found for “\(word)”.") }
                if let page = word.addingPercentEncoding(withAllowedCharacters: .alphanumerics).flatMap({ URL(string: "https://en.wiktionary.org/wiki/\($0)") }) {
                    Link("Look it up on Wiktionary", destination: page)
                }
                ForEach(suggestions, id: \.self) { suggestion in Button(suggestion) { word = suggestion } }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Palette.background)
        .searchable(text: $word, placement: .navigationBarDrawer(displayMode: .always), prompt: "Word or phrase")
        .textInputAutocapitalization(.never)
        .navigationTitle("Dictionary")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: word) {
            entries = WordDictionary.shared?.lookUp(word) ?? []
            suggestions = entries.isEmpty ? WordDictionary.shared?.file.words(startingWith: word, limit: 20) ?? [] : []
        }
    }
}

private extension DictionaryEntry {
    var kindName: String? {
        [
            "n": "noun", "v": "verb", "a": "adjective", "r": "adverb", "p": "pronoun", "i": "preposition",
            "c": "conjunction", "d": "determiner", "x": "helping verb",
        ][code]
    }
}
