import SwiftUI
import SwiftData

struct QueueView: View {
    let audioManager: AudioPlayerManager
    @Environment(\.dismiss) private var dismiss
    @State private var playTap = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 14) {
                    ForEach(audioManager.songQueue, id: \.persistentModelID) { song in
                        let current = audioManager.currentSong?.persistentModelID == song.persistentModelID
                        Button { playTap += 1; audioManager.play(song: song) } label: {
                            HStack(spacing: 12) {
                                AlbumArtwork(song: song, size: 50)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(song.title).font(.headline)
                                    Text(song.artist ?? "Unknown Artist").font(.subheadline)
                                }.lineLimit(1)
                                Spacer()
                                if current { RouteIcon(.playing, size: 20) }
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(PlayerButtonStyle())
                        .accessibilityValue(current ? "Now playing" : "")
                    }
                }.padding()
            }
            .overlay {
                if audioManager.songQueue.isEmpty {
                    ContentUnavailableView("Queue is empty", systemImage: "music.note.list")
                }
            }
            .background(Palette.paper.ground.ignoresSafeArea())
            .navigationTitle("Up next")
            .sensoryFeedback(.impact(weight: .light), trigger: playTap)
            .toolbar {
                Button { dismiss() } label: { RouteIcon(.close, size: 18) }
                    .accessibilityLabel("Close queue")
            }
        }
        .presentationDetents([.medium, .large])
    }
}
