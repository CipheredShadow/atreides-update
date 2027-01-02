import SwiftUI

/// A newer version of the app on GitHub. Only Apple's own tools can install it, so the app can just tell about it.
struct AppUpdate: Decodable, Equatable {
    private struct Release: Decodable {
        let tag_name: String
        let html_url: String
    }

    let version: String
    let page: URL

    static let releases = URL(string: "https://api.github.com/repos/CipheredShadow/atreides-update/releases?per_page=30")!

    static func newest(in data: Data, after current: String) throws -> AppUpdate? {
        try JSONDecoder().decode([Release].self, from: data)
            .filter { $0.tag_name.hasPrefix("ios-") }
            .compactMap { release in URL(string: release.html_url).map { AppUpdate(version: String(release.tag_name.dropFirst(4)), page: $0) } }
            .filter { isNewer($0.version, than: current) }
            .max { isNewer($1.version, than: $0.version) }
    }

    static func isNewer(_ version: String, than other: String) -> Bool { version.compare(other, options: .numeric) == .orderedDescending }

    static var current: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }
}

struct UpdateCheck: View {
    private enum State { case idle, looking, newest, found(AppUpdate), failed(String) }

    @SwiftUI.State private var state = State.idle

    var body: some View {
        switch state {
        case .idle: button
        case .looking: HStack { Text("Looking for updates"); Spacer(); ProgressView() }
        case .newest: Label("You have the newest version", systemImage: "checkmark.circle")
        case let .found(update):
            VStack(alignment: .leading, spacing: 8) {
                Text("Atreides \(update.version) is out").font(.headline)
                Text("Download it there and install it from your computer, as you did with this one. Your library stays.").font(.subheadline).foregroundStyle(Palette.secondaryText)
                Link("Open the download page", destination: update.page)
            }
        case let .failed(reason):
            Text(reason)
            button
        }
    }

    private var button: some View {
        Button("Check for updates") {
            state = .looking
            Task {
                do { state = try AppUpdate.newest(in: await Web.data(from: AppUpdate.releases), after: AppUpdate.current).map(State.found) ?? .newest } catch {
                    state = .failed(error.localizedDescription)
                }
            }
        }
    }
}
