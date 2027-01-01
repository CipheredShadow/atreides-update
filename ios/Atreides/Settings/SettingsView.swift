import LocalAuthentication
import SwiftUI
import UniformTypeIdentifiers
import WebKit

struct SettingsView: View {
    var body: some View {
        List {
            Section {
                NavigationLink { AppearanceSettings() } label: { Label("Appearance", systemImage: "paintpalette") }
                NavigationLink { LibrarySettings() } label: { Label("Library and downloads", systemImage: "books.vertical") }
                NavigationLink { ReaderSettings() } label: { Label("Reader", systemImage: "book") }
                NavigationLink { TrackingSettings() } label: { Label("Tracking", systemImage: "arrow.triangle.2.circlepath") }
                NavigationLink { BookSettings() } label: { Label("Books", systemImage: "book.closed") }
                NavigationLink { DataSettings() } label: { Label("Backup and storage", systemImage: "externaldrive") }
                NavigationLink { SecuritySettings() } label: { Label("Security", systemImage: "lock") }
            }
            .listRowBackground(Palette.card)
        }
        .settingsLook("Settings")
    }
}

extension View {
    func settingsLook(_ title: String) -> some View {
        scrollContentBackground(.hidden).background(Palette.background).navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}

private struct AppearanceSettings: View {
    @AppStorage("appearance") private var appearance = Appearance.system
    @AppStorage("accent") private var accent = Accent.leaf

    var body: some View {
        Form {
            Group {
                Picker("Theme", selection: $appearance) { ForEach(Appearance.allCases, id: \.self) { Text($0.rawValue.capitalized) } }.pickerStyle(.inline)
                Picker("Color", selection: $accent) { ForEach(Accent.allCases, id: \.self) { Text($0.rawValue.capitalized) } }.pickerStyle(.inline)
            }
            .listRowBackground(Palette.card)
        }
        .settingsLook("Appearance")
    }
}

private struct LibrarySettings: View {
    @AppStorage("update_hours") private var hours = 12
    @AppStorage("update_skips_completed") private var skipsCompleted = true
    @AppStorage("download_new") private var downloadsNew = false
    @AppStorage("download_wifi") private var onlyWifi = true
    @AppStorage("delete_read") private var deletesRead = false

    var body: some View {
        Form {
            Group {
                Section {
                    NavigationLink("Categories") { CategoriesView() }
                }
                Section {
                    Picker("Look for new chapters", selection: $hours) {
                        Text("Only by hand").tag(0)
                        Text("Every 6 hours").tag(6)
                        Text("Every 12 hours").tag(12)
                        Text("Every day").tag(24)
                        Text("Every week").tag(168)
                    }
                    Toggle("Skip completed novels", isOn: $skipsCompleted)
                } header: {
                    Text("Updates")
                } footer: {
                    Text("iPhone apps can't do this while they are closed, so it happens when you open Atreides.")
                }
                Section("Downloads") {
                    Toggle("Download new chapters", isOn: $downloadsNew)
                    Toggle("Only on Wi-Fi", isOn: $onlyWifi)
                    Toggle("Delete after reading", isOn: $deletesRead)
                }
            }
            .listRowBackground(Palette.card)
        }
        .settingsLook("Library and downloads")
    }
}

private struct ReaderSettings: View {
    @AppStorage("manga_mode") private var mode = MangaMode.rightToLeft
    @AppStorage("keep_screen_on") private var keepsScreenOn = true
    @AppStorage("manga_page_number") private var showsPageNumber = true
    @AppStorage("speech_rate") private var rate = 1.0

    var body: some View {
        Form {
            Group {
                Section("Manga") {
                    Picker("Usual reading mode", selection: $mode) { ForEach(MangaMode.allCases, id: \.self) { Text($0.name) } }
                    Toggle("Show the page number", isOn: $showsPageNumber)
                }
                Section("Novels and books") { SpeechRatePicker(rate: $rate) }
                Section { Toggle("Keep the screen on", isOn: $keepsScreenOn) } footer: { Text("Text size, colors and margins are in the reader itself, under the letters at the top.") }
            }
            .listRowBackground(Palette.card)
        }
        .settingsLook("Reader")
    }
}

struct SpeechRatePicker: View {
    @Binding var rate: Double
    var body: some View {
        Picker("Read aloud speed", selection: $rate) { ForEach([0.5, 0.75, 1, 1.25, 1.5, 1.75, 2], id: \.self) { Text("\($0.formatted())×") } }
    }
}

private struct BookSettings: View {
    var body: some View {
        Form {
            Group {
                Section("Dropbox") { NavigationLink("Account and folder") { DropboxSettings() } }
                ImportListView()
            }
            .listRowBackground(Palette.card)
        }
        .settingsLook("Books")
    }
}

struct DataSettings: View {
    @EnvironmentObject private var backups: BackupStore
    @EnvironmentObject private var library: LibraryStore
    @AppStorage("backup_days") private var days = 1
    @State private var isChoosing = false
    @State private var sending: FileToSend?
    @State private var sizes: [(name: String, bytes: Int64)] = []
    @State private var isClearing = false

    var body: some View {
        Form {
            Group {
                Section {
                    Button("Create a backup") { Task { sending = await backups.create().map(FileToSend.init) } }
                    Button("Restore a backup") { isChoosing = true }
                    Picker("Back up automatically", selection: $days) {
                        Text("Off").tag(0)
                        Text("Every day").tag(1)
                        Text("Every week").tag(7)
                    }
                    if backups.createdAt > 0 { LabeledContent("Last backup", value: Date(timeIntervalSince1970: backups.createdAt).formatted(date: .abbreviated, time: .shortened)) }
                } header: {
                    HStack {
                        Text("Backup")
                        if backups.isBusy { ProgressView() }
                    }
                } footer: {
                    Text("Takes .tachibk files from Atreides and Mihon on Android, and makes the same kind. Book files and your Circle are not in them. Backups are in the Files app, under On My iPhone > Atreides > Backups.")
                }
                .disabled(backups.isBusy)
                Section("Storage") {
                    ForEach(sizes, id: \.name) { LabeledContent($0.name, value: ByteCountFormatter.string(fromByteCount: $0.bytes, countStyle: .file)) }
                    Button("Clear website logins and cookies", role: .destructive) { isClearing = true }
                }
            }
            .listRowBackground(Palette.card)
        }
        .settingsLook("Backup and storage")
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.data]) { if case let .success(file) = $0 { Task { await backups.restore(file) } } }
        .sheet(item: $sending) { ShareSheet(items: [$0.url]) }
        .confirmationDialog("This logs you out of the novel sites you opened in the app.", isPresented: $isClearing, titleVisibility: .visible) {
            Button("Clear", role: .destructive) {
                HTTPCookieStorage.shared.removeCookies(since: .distantPast)
                WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {}
            }
        }
        .task {
            let folder = library.folder
            sizes = await Task.detached {
                [("Books", "Books"), ("Manga", "Manga"), ("Downloaded chapters", "Texts"), ("Covers", "Covers")].map { name, path in
                    let files = FileManager.default.enumerator(at: folder.appendingPathComponent(path), includingPropertiesForKeys: [.fileSizeKey])
                    return (name, (files?.allObjects as? [URL] ?? []).reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) })
                }
            }.value
        }
    }
}

private struct SecuritySettings: View {
    @EnvironmentObject private var lock: AppLock
    @AppStorage("lock") private var isLocking = false
    @AppStorage("lock_minutes") private var minutes = 0
    @AppStorage("hide_in_switcher") private var hides = false

    var body: some View {
        Form {
            Group {
                Section {
                    Toggle("Lock with Face ID or passcode", isOn: Binding(get: { isLocking }, set: { isOn in
                        // Turned on or off only by who can unlock it
                        Task { if await lock.authenticate() { isLocking = isOn } }
                    }))
                    if isLocking {
                        Picker("Lock", selection: $minutes) {
                            Text("Right away").tag(0)
                            Text("After 1 minute").tag(1)
                            Text("After 5 minutes").tag(5)
                            Text("After 30 minutes").tag(30)
                            Text("Only when the app was closed").tag(-1)
                        }
                    }
                }
                Section { Toggle("Hide the app in the app switcher", isOn: $hides) }
            }
            .listRowBackground(Palette.card)
        }
        .settingsLook("Security")
    }
}

/// Keeps others out of the app, if the user wants that.
@MainActor
final class AppLock: ObservableObject {
    @Published private(set) var isLocked = UserDefaults.standard.bool(forKey: "lock") { didSet { cover() } }
    private var isHiding = false
    /// A window of its own, since what is shown over the app, such as a reader, would be over a view in it.
    private var window: UIWindow?
    private var leftAt: Date?
    private var isAsking = false

    func cover(_ isHiding: Bool? = nil) {
        self.isHiding = isHiding ?? self.isHiding
        guard isLocked || self.isHiding else {
            window = nil
            return
        }
        guard window == nil, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.rootViewController = UIHostingController(rootView: LockView().environmentObject(self).tint(Palette.primary))
        window.isHidden = false
        self.window = window
    }

    func authenticate() async -> Bool {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return false }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock Atreides")) ?? false
    }

    func unlock() async {
        guard isLocked, !isAsking else { return }
        isAsking = true
        if await authenticate() { isLocked = false }
        isAsking = false
    }

    func left() { leftAt = leftAt ?? Date() }

    func returned() {
        defer { leftAt = nil }
        let minutes = UserDefaults.standard.integer(forKey: "lock_minutes")
        guard UserDefaults.standard.bool(forKey: "lock"), let leftAt, minutes >= 0 else { return }
        if Date().timeIntervalSince(leftAt) >= Double(minutes) * 60 { isLocked = true }
    }
}

struct LockView: View {
    @EnvironmentObject private var lock: AppLock

    var body: some View {
        VStack(spacing: 20) {
            Text("Atreides").font(.pageTitle)
            if lock.isLocked { Button("Unlock") { Task { await lock.unlock() } }.buttonStyle(PrimaryButton()) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.background.ignoresSafeArea())
        .task(id: lock.isLocked) { await lock.unlock() }
    }
}
