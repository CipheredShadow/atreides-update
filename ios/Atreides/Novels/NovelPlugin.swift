import CryptoKit
import Foundation

/// What a repository tells about a plugin of LNReader.
struct NovelListing: Codable, Identifiable, Equatable, Hashable {
    var id: String
    var name: String
    var site: String
    var lang: String
    var version: String
    var url: String
    var iconUrl: String?

    var sourceId: Int64 { NovelSourceId.of(id) }

    /// Repositories give the name of the language in itself, some with marks for the direction of the text.
    var language: String { lang.filter { $0.isLetter || $0.isWhitespace || $0 == "," } }

    func isNewer(than other: NovelListing) -> Bool { version.compare(other.version, options: .numeric) == .orderedDescending }
}

/// An installed plugin, with what it told about itself when it was installed.
struct NovelPlugin: Codable, Identifiable, Equatable {
    struct Details: Codable, Equatable {
        var filters: [PluginField] = []
        var settings: [PluginField] = []
        var imageHeaders: [String: String?] = [:]
    }

    var listing: NovelListing
    var details = Details()

    var id: String { listing.id }
    var sourceId: Int64 { listing.sourceId }
    var site: String { listing.site.hasSuffix("/") ? String(listing.site.dropLast()) : listing.site }
}

/// A filter or a setting.
struct PluginField: Codable, Equatable, Identifiable {
    struct Option: Codable, Equatable, Hashable {
        var label: String?
        var value: JSON?
    }

    var key: String
    var label: String?
    var type: String?
    var value: JSON?
    var options: [Option]?

    var id: String { key }
    var title: String { label.flatMap { $0.isEmpty ? nil : $0 } ?? key }
}

/// A value of which the type isn't known before.
enum JSON: Codable, Equatable, Hashable {
    case text(String), number(Double), flag(Bool), list([JSON]), object([String: JSON]), null

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let flag = try? value.decode(Bool.self) { self = .flag(flag) }
        else if let number = try? value.decode(Double.self) { self = .number(number) }
        else if let text = try? value.decode(String.self) { self = .text(text) }
        else if let list = try? value.decode([JSON].self) { self = .list(list) }
        else { self = .object(try value.decode([String: JSON].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .text(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .flag(value): try container.encode(value)
        case let .list(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    /// As the scripts take it.
    var any: Any {
        switch self {
        case let .text(value): value
        case let .number(value): value
        case let .flag(value): value
        case let .list(value): value.map(\.any)
        case let .object(value): value.mapValues(\.any)
        case .null: NSNull()
        }
    }

    var string: String? {
        switch self {
        case let .text(value): value
        case let .number(value): value == value.rounded() ? String(Int(value)) : String(value)
        case let .flag(value): String(value)
        default: nil
        }
    }

    var strings: [String] { if case let .list(values) = self { values.compactMap(\.string) } else { [] } }
    subscript(key: String) -> JSON? { if case let .object(values) = self { values[key] } else { nil } }
}

/// The ids of sources that novel plugins provide, as on Android. They can be told from others when the plugin is gone.
enum NovelSourceId {
    private static let mark: Int64 = 0x4E4F56

    static func of(_ plugin: String) -> Int64 {
        Insecure.MD5.hash(data: Data(plugin.utf8)).prefix(5).reduce(mark) { $0 << 8 | Int64($1) }
    }

    static func contains(_ id: Int64) -> Bool { id >> 40 == mark }
}
