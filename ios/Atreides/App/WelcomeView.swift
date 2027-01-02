import SwiftUI

/// What to begin with, shown once.
struct WelcomeView: View {
    @EnvironmentObject private var backups: BackupStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("welcomed") private var isWelcomed = false
    @AppStorage("appearance") private var appearance = Appearance.system
    @AppStorage("goal_minutes") private var goal = 20
    @State private var isChoosing = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Theme", selection: $appearance) { ForEach(Appearance.allCases, id: \.self) { Text($0.rawValue.capitalized) } }
                    Stepper("Read \(goal) minutes a day", value: $goal, in: 5...120, step: 5)
                } header: {
                    Text("You can change all of this later in Settings.").textCase(nil)
                }
                Section {
                    Button("Restore a backup") { isChoosing = true }
                } footer: {
                    Text("Brings your library and what you read from Atreides or Mihon on Android.")
                }
            }
            .settingsLook("Welcome to your shelf")
            .toolbar { Button("Start") { dismiss() } }
        }
        .tint(Palette.primary)
        .onDisappear { isWelcomed = true }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.data]) { result in
            guard case let .success(file) = result else { return }
            dismiss()
            Task { await backups.restore(file) }
        }
    }
}
