import Foundation

enum TrackStatus: Int, CaseIterable, Codable {
    case reading, completed, onHold, dropped, planned, rereading

    var name: String { ["Reading", "Completed", "On hold", "Dropped", "Plan to read", "Reading again"][rawValue] }
}

/// A title on the list of a tracker.
struct Track: Identifiable, Equatable {
    var id: Int64 = 0
    var itemId: Int64
    var trackerId: Int64
    var remoteId: Int64
    var url: String
    /// The entry on the user's list, where it has an id of its own.
    var libraryId: Int64?
    var title: String
    /// The last chapter, or the page for trackers of books.
    var progress = 0.0
    var total = 0
    var status = TrackStatus.planned
    /// As the tracker counts it.
    var score = 0.0
    var startedAt: Date?
    var finishedAt: Date?
    var isPrivate = false
}

struct TrackResult: Identifiable, Equatable {
    var id: Int64
    var title: String
    var url: String
    var cover: String?
    var summary = ""
    var details = ""
    var total = 0
}

struct TrackAccount: Codable, Equatable {
    var id: String
    var name: String
    /// How the user gives scores, for AniList.
    var format: String?
}

/// A site that keeps a list of what the user reads.
protocol Tracker: Sendable {
    var id: Int64 { get }
    var name: String { get }
    var types: Set<ContentType> { get }
    /// What the site calls each status, which is also how backups keep it.
    var codes: [(status: TrackStatus, code: Int64)] { get }
    var countsPages: Bool { get }
    var hasDates: Bool { get }

    func account() async throws -> TrackAccount
    func logout() async
    func search(_ query: String, type: ContentType) async throws -> [TrackResult]
    /// What is on the user's list, or nil if the title isn't there.
    func find(_ track: Track, account: TrackAccount) async throws -> Track?
    func add(_ track: Track, account: TrackAccount) async throws -> Track
    func save(_ track: Track, account: TrackAccount) async throws -> Track
    func delete(_ track: Track, account: TrackAccount) async throws
    func scores(_ account: TrackAccount) -> [(name: String, value: Double)]
}

extension Tracker {
    var countsPages: Bool { false }
    var hasDates: Bool { true }

    var statuses: [TrackStatus] { codes.map(\.status) }
    func code(of status: TrackStatus) -> Int64 { codes.first { $0.status == status }?.code ?? codes[0].code }
    func status(_ code: Int64) -> TrackStatus { codes.first { $0.code == code }?.status ?? .reading }

    func scoreName(_ score: Double, _ account: TrackAccount) -> String {
        guard score > 0 else { return "None" }
        return scores(account).min { abs($0.value - score) < abs($1.value - score) }?.name ?? score.formatted()
    }
}

struct TrackProblem: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

/// Requests to the API of a tracker.
enum TrackRequest {
    static func json(_ url: String, method: String = "GET", body: Any? = nil) throws -> URLRequest {
        guard let url = URL(string: url) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    static func check(_ service: String, _ data: Data, _ status: Int) throws -> JSON {
        let answer = (try? JSONDecoder().decode(JSON.self, from: data)) ?? .null
        if case let .list(errors)? = answer["errors"], let text = errors.first?["message"]?.string { throw TrackProblem("\(service): \(text)") }
        guard (200..<300).contains(status) else {
            throw TrackProblem("\(service): \(answer["message"]?.string ?? answer["error"]?.string ?? "error") (\(status))")
        }
        return answer
    }
}

extension JSON {
    var items: [JSON] { if case let .list(items) = self { items } else { [] } }
    var double: Double? { if case let .number(value) = self { value } else { string.flatMap(Double.init) } }
    var int: Int? { double.map { Int($0) } }
    subscript(path path: String...) -> JSON? { path.reduce(JSON?.some(self)) { $0?[$1] } }
}

enum TrackDate {
    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter
    }

    static func text(_ date: Date?) -> String? { date.map(formatter("yyyy-MM-dd").string) }

    /// Some dates have no day or month.
    static func date(_ text: String?) -> Date? {
        guard let text, let format = [10: "yyyy-MM-dd", 7: "yyyy-MM", 4: "yyyy"][text.count] else { return nil }
        return formatter(format).date(from: text)
    }
}
