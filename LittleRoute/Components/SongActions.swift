import SwiftUI
import SwiftData

/// Favorite, play next and delete: the long-press menu on every song.
@MainActor
@Observable
final class SongActions {
    var pendingDeletion: Song?
}

extension View {
    func songMenu(_ song: Song, actions: SongActions, onOpen: @escaping () -> Void = {},
                  onRemoveFromPlaylist: (() -> Void)? = nil, onRemoveFromQueue: (() -> Void)? = nil,
                  inside bubble: (context: MusicContext, onRemove: () -> Void)? = nil) -> some View {
        modifier(SongMenu(song: song, actions: actions, onOpen: onOpen, onRemoveFromPlaylist: onRemoveFromPlaylist,
                          onRemoveFromQueue: onRemoveFromQueue, bubble: bubble))
    }

    func dialogs(for actions: SongActions) -> some View { modifier(DeletionDialog(actions: actions)) }
}

private struct SongMenu: ViewModifier {
    let song: Song
    let actions: SongActions
    let onOpen: () -> Void
    let onRemoveFromPlaylist: (() -> Void)?
    let onRemoveFromQueue: (() -> Void)?
    let bubble: (context: MusicContext, onRemove: () -> Void)?
    private let audio = AudioPlayerManager.shared
    @Environment(\.palette) private var palette

    private var isFavorite: Bool { audio.history.favorites.contains(song.listeningID) }
    private var isCurrent: Bool { audio.currentSong?.songName == song.songName }
    private var favoriteTitle: LocalizedStringKey { isFavorite ? "Remove from favorites" : "Favorite" }

    func body(content: Content) -> some View {
        content
            .contextMenu {
                Button(favoriteTitle, systemImage: isFavorite ? "heart.slash" : "heart", action: toggleFavorite)
                Button("Play next", systemImage: "text.line.first.and.arrowtriangle.forward", action: playNext)
                    .disabled(isCurrent)
                if let onRemoveFromPlaylist {
                    Button("Remove from playlist", systemImage: "minus.circle", action: onRemoveFromPlaylist)
                }
                if let onRemoveFromQueue {
                    Button("Remove from queue", systemImage: "minus.circle", action: onRemoveFromQueue)
                }
                if let bubble {
                    Button("Remove from \(bubble.context.displayName)", systemImage: "minus.circle", action: bubble.onRemove)
                        .disabled(audio.isImporting)
                }
                if song.isImported {
                    Button("Delete", systemImage: "trash", role: .destructive) { actions.pendingDeletion = song }
                        .disabled(audio.isImporting)
                }
            } preview: {
                SongRow(song: song, showsContexts: true)
                    .padding(Space.l)
                    .frame(width: 320)
                    .foregroundStyle(palette.ink)
                    .background(palette.ground)
                    .environment(\.palette, palette)
                    .onAppear(perform: onOpen)
            }
            .accessibilityActions {
                Button(favoriteTitle, action: toggleFavorite)
                if !isCurrent { Button("Play next", action: playNext) }
                if let onRemoveFromPlaylist { Button("Remove from playlist", action: onRemoveFromPlaylist) }
                if let onRemoveFromQueue { Button("Remove from queue", action: onRemoveFromQueue) }
                if song.isImported && !audio.isImporting {
                    Button("Delete") { actions.pendingDeletion = song }
                }
            }
    }

    private func toggleFavorite() { audio.history.toggleFavorite(song.listeningID) }

    private func playNext() {
        ContextHold.hold()
        audio.playNext(song)
    }
}

private struct DeletionDialog: ViewModifier {
    @Bindable var actions: SongActions
    @Environment(\.modelContext) private var modelContext

    func body(content: Content) -> some View {
        content.alert("Delete this song?", isPresented: Binding(
            get: { actions.pendingDeletion != nil },
            set: { if !$0 { actions.pendingDeletion = nil } }
        ), presenting: actions.pendingDeletion) { song in
            Button("Delete", role: .destructive) {
                AudioPlayerManager.shared.deleteImportedSong(song, modelContext: modelContext)
            }
            Button("Cancel", role: .cancel) {}
        } message: { song in
            Text("“\(song.title)” and its audio will be removed. To get it back, import the original file again.")
        }
    }
}
