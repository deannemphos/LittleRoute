import SwiftUI
import SwiftData

/// Puts one playlist's songs in order, the same way as the queue.
struct PlaylistOrderScreen: View {
    let playlistID: Playlist.ID
    private let audio = AudioPlayerManager.shared
    @Environment(\.dismiss) private var dismiss
    @Query(sort: LibrarySort.title.descriptors) private var library: [Song]

    var body: some View {
        let playlist = audio.playlists[playlistID]
        VStack(spacing: 0) {
            ScreenHeader(title: playlist?.name ?? "", onBack: { dismiss() })
            ReorderableSongs(songs: playlist?.members(of: library.filter(\.isImported)) ?? [], onMove: move) {
                EmptyView()
            } row: { song in
                SongRow(song: song)
            }
        }
        .screen(.paper)
    }

    private func move(_ song: Song, after previous: Song?) {
        audio.editPlaylists(songs: library) {
            $0.move(song.listeningID, after: previous?.listeningID, in: playlistID)
        }
    }
}
