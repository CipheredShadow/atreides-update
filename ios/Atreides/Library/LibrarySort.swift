import Foundation

enum LibrarySort: String, CaseIterable {
    case title, lastRead, added, unread, updated

    var name: String {
        switch self {
        case .title: "Title"
        case .lastRead: "Last read"
        case .added: "Date added"
        case .unread: "Unread chapters"
        case .updated: "Last checked"
        }
    }

    /// Dates and counts start with the highest, titles with A.
    func sorted(_ items: [LibraryItem], isReversed: Bool) -> [LibraryItem] {
        let byTitle = items.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        let sorted: [LibraryItem]
        switch self {
        case .title: sorted = byTitle
        case .lastRead: sorted = byTitle.sorted { ($0.openedAt ?? .distantPast) > ($1.openedAt ?? .distantPast) }
        case .added: sorted = byTitle.sorted { ($0.addedAt ?? .distantPast) > ($1.addedAt ?? .distantPast) }
        case .unread: sorted = byTitle.sorted { $0.unreadCount > $1.unreadCount }
        case .updated: sorted = byTitle.sorted { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
        }
        return isReversed ? sorted.reversed() : sorted
    }
}

enum LibraryFilter: String, CaseIterable {
    case all, unread, started, finished

    var name: String { self == .unread ? "Not finished" : rawValue.capitalized }

    func includes(_ item: LibraryItem) -> Bool {
        switch self {
        case .all: true
        case .unread: !item.isFinished
        case .started: item.isReading
        case .finished: item.isFinished
        }
    }
}
