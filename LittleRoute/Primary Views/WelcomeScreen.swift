import SwiftUI

/// Before there is any music: one line of text and one thing to press.
struct WelcomeScreen: View {
    let onSettings: () -> Void
    @Environment(\.musicPicker) private var musicPicker

    var body: some View {
        PlayerScreen(context: .all, pose: .waiting, onSettings: onSettings) {
            BlankDisc()
        } deck: { height in
            NoteDeck(height: height) {
                Text("Add your music").type(.display).accessibilityAddTraits(.isHeader)
            } square: {
                ActionSquare(icon: .add, label: "Choose music from Files", primary: true, action: musicPicker.open)
                    .disabled(AudioPlayerManager.shared.isImporting)
                    .accessibilityIdentifier("firstImport")
            }
        }
    }
}
