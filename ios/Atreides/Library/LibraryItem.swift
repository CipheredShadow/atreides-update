import Foundation
import SwiftUI

enum ContentType: String, Codable, CaseIterable {
    case manga, novel, book

    var title: String { self == .manga ? "Manga" : rawValue.capitalized + "s" }
}

struct LibraryItem: Codable, Identifiable, Equatable {
    enum Format: String, Codable { case epub, pdf }

    var id = UUID()
    var type = ContentType.book
    var title: String
    var author: String?
    var summary: String?
    var format: Format
    /// Name in the folder of books. Where that folder is changes when the app is updated.
    var file: String
    var hasCover = false
    /// Out of `TextProgress.maximum`.
    var progress = 0
    var pageCount: Int?
    var addedAt = Date()
    var openedAt: Date?
    var finishedAt: Date?
    var rating: Double?

    var percent: Int { progress * 100 / TextProgress.maximum }
    var isReading: Bool { openedAt != nil && finishedAt == nil }
    var page: Int { Int((Double(progress) / Double(TextProgress.maximum) * Double(max((pageCount ?? 1) - 1, 0))).rounded()) }
}

struct Highlight: Codable, Identifiable, Equatable {
    enum Tint: String, Codable, CaseIterable {
        case amber, green, blue, rose

        var css: String {
            switch self {
            case .amber: "#f0be6d80"
            case .green: "#7fc79280"
            case .blue: "#7db4e880"
            case .rose: "#ec9bb080"
            }
        }

        var color: Color {
            switch self {
            case .amber: Color(light: 0xF0BE6D, dark: 0xF0BE6D)
            case .green: Color(light: 0x7FC792, dark: 0x7FC792)
            case .blue: Color(light: 0x7DB4E8, dark: 0x7DB4E8)
            case .rose: Color(light: 0xEC9BB0, dark: 0xEC9BB0)
            }
        }
    }

    var id: Int
    var itemId: UUID
    var section: Int
    var start: Int
    var end: Int
    var quote: String
    var note = ""
    var tint = Tint.amber
    var chapter: String
    var createdAt = Date()
}
