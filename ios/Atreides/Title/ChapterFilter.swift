import Foundation

/// How the chapters of a title are shown, kept in the same bits as on Android so that backups keep it.
struct ChapterFilter: Equatable {
    private static let ascending = 0x1, unread = 0x2, read = 0x4, downloaded = 0x8, bookmarked = 0x20

    var flags: Int

    private func has(_ bit: Int) -> Bool { flags & bit != 0 }
    private mutating func set(_ bit: Int, _ isOn: Bool) { flags = isOn ? flags | bit : flags & ~bit }

    var isAscending: Bool { get { has(Self.ascending) } set { set(Self.ascending, newValue) } }
    var onlyDownloaded: Bool { get { has(Self.downloaded) } set { set(Self.downloaded, newValue) } }
    var onlyBookmarked: Bool { get { has(Self.bookmarked) } set { set(Self.bookmarked, newValue) } }
    var onlyUnread: Bool {
        get { has(Self.unread) }
        set {
            set(Self.read, false)
            set(Self.unread, newValue)
        }
    }

    var isActive: Bool { onlyUnread || onlyDownloaded || onlyBookmarked }

    /// - Parameter chapters: the newest first.
    func apply(to chapters: [Chapter]) -> [Chapter] {
        let shown = chapters.filter { (!onlyUnread || !$0.isRead) && (!onlyDownloaded || $0.isDownloaded) && (!onlyBookmarked || $0.isBookmarked) }
        return isAscending ? shown.reversed() : shown
    }
}
