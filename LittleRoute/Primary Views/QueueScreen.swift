import SwiftUI

/// What plays next, on the ground of the current context. The current song comes first.
struct QueueScreen: View {
    private let audio = AudioPlayerManager.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: "Queue", onBack: { dismiss() })
            QueueList()
        }
        .screen(audio.currentContext.palette)
    }
}

/// The queue beside the player on an open iPhone Duo. It is always there, so it has no back button.
struct QueueTray: View {
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScreenTitle("Queue")
                .padding(.horizontal, Space.margin)
                .padding(.top, Space.l)
            QueueList()
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background { palette.tone.ignoresSafeArea() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("queueTray")
    }
}

private struct QueueList: View {
    private let audio = AudioPlayerManager.shared
    @State private var actions = SongActions()
    @State private var playTap = 0

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(upcoming) { song in
                    let isCurrent = audio.currentSong?.persistentModelID == song.persistentModelID
                    Button {
                        playTap += 1
                        audio.play(song: song)
                    } label: {
                        SongRow(song: song, isCurrent: isCurrent, isPlaying: !audio.isPaused)
                    }
                    .buttonStyle(PlayerButtonStyle())
                    .songMenu(song, actions: actions)
                }
            }
            .padding(.horizontal, Space.margin)
            .padding(.vertical, Space.s)
        }
        .scrollIndicators(.hidden)
        .fadesAtEdges()
        .sensoryFeedback(.impact(weight: .light), trigger: playTap)
        .dialogs(for: actions)
    }

    private var upcoming: [Song] {
        let queue = audio.songQueue
        let current = queue.firstIndex { $0.persistentModelID == audio.currentSong?.persistentModelID } ?? 0
        return Array(queue[current...] + queue[..<current])
    }
}
