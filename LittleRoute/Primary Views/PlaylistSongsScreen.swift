import SwiftUI
import SwiftData

/// Picks library songs to add to one playlist.
struct PlaylistSongsScreen: View {
    let playlistID: Playlist.ID
    private let audio = AudioPlayerManager.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: LibrarySort.title.descriptors) private var library: [Song]
    /// In the order they were tapped, which is the order they are added in.
    @State private var selection: [String] = []

    var body: some View {
        let playlist = audio.playlists[playlistID]
        let members = Set(playlist?.songIDs ?? [])
        let songs = library.filter { playlist != nil && $0.isImported && !members.contains($0.listeningID) }
        VStack(spacing: 0) {
            ScreenHeader(title: selection.isEmpty ? "Add songs" : "\(selection.count)", onBack: { dismiss() })
            ScrollView {
                LazyVStack(spacing: 0) {
                    if songs.isEmpty {
                        Text("Every song is already here").type(.body)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(songs) { row($0) }
                }
                .padding(.horizontal, Space.margin)
                .padding(.vertical, Space.s)
            }
            .scrollIndicators(.hidden)
            if !selection.isEmpty {
                SquareRow(height: 72) {
                    ActionSquare(icon: .check, label: "Add to playlist", primary: true, action: add).squareSpan(3)
                }
                .frame(maxWidth: Size.content)
                .padding(.horizontal, Space.margin)
                .padding(.vertical, Space.s)
                .transition(reduceMotion ? .identity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .screen(.paper)
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func row(_ song: Song) -> some View {
        let isSelected = selection.contains(song.listeningID)
        return Button {
            withAnimation(reduceMotion ? nil : .snappy) {
                if isSelected { selection.removeAll { $0 == song.listeningID } } else { selection.append(song.listeningID) }
            }
        } label: {
            ListRow(title: song.title, detail: song.artist ?? "Unknown artist") {
                Cover(song: song, size: Size.hit)
            } trailing: {
                Tick(isOn: isSelected, rest: \.shade)
            }
        }
        .buttonStyle(PlayerButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("pick.\(song.songName)")
    }

    private func add() {
        audio.editPlaylists(songs: library) { $0.add(selection, to: playlistID) }
        dismiss()
    }
}
