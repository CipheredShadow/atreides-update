import SwiftUI

@main
struct AtreidesApp: App {
    @StateObject private var library = LibraryStore()
    @AppStorage("appearance") private var appearance = Appearance.system

    init() { NavigationLook.apply() }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(library)
                .preferredColorScheme(appearance.colorScheme)
                .onOpenURL { url in Task { await library.add([url]) } }
        }
    }
}

enum Appearance: String, CaseIterable {
    case system, light, dark

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
