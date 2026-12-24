import SwiftUI

/// What plays next, on the ground of the current context. The current song comes first.
struct QueueScreen: View {
    private let audio = AudioPlayerManager.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var actions = SongActions()
    @State private var playTap = 0

    var body: some View {
        let upcoming = audio.upcomingSongs
        VStack(spacing: 0) {
            ScreenHeader(title: "Queue", onBack: { dismiss() }) {
                if audio.currentSong != nil && !upcoming.isEmpty {
                    IconButton(icon: .clear, label: "Clear what's next") { edit { audio.clearUpcomingSongs() } }
                        .accessibilityIdentifier("clearQueue")
                }
            }
            ReorderableSongs(songs: upcoming, onMove: audio.moveInQueue) {
                if let song = audio.currentSong {
                    row(song, isCurrent: true)
                        .songMenu(song, actions: actions)
                        .padding(.trailing, DragGrip.width)
                }
            } row: { song in
                row(song, isCurrent: false)
                    .songMenu(song, actions: actions, onRemoveFromQueue: { edit { audio.removeFromQueue([song]) } })
            }
        }
        .screen(audio.currentContext.palette)
        .sensoryFeedback(.impact(weight: .light), trigger: playTap)
        .dialogs(for: actions)
    }

    private func row(_ song: Song, isCurrent: Bool) -> some View {
        Button {
            playTap += 1
            audio.play(song: song)
        } label: {
            SongRow(song: song, isCurrent: isCurrent, isPlaying: !audio.isPaused)
        }
        .buttonStyle(PlayerButtonStyle())
    }

    private func edit(_ change: () -> Void) {
        withAnimation(reduceMotion ? nil : .snappy, change)
    }
}
