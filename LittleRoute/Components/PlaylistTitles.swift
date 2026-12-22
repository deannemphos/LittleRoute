import SwiftUI

/// Library and every playlist, side by side at display size. The one on view is solid.
struct PlaylistTitles: View {
    /// Replaces the selected name while the list shows something narrower, such as one album.
    let selectedTitle: String?
    let playlists: [Playlist]
    let selectedID: Playlist.ID?
    let actions: PlaylistActions
    let onSelect: (Playlist.ID?) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Display letters hang below their line, where the scroll view would clip them.
    private static let descenderRoom = Space.m

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    title("Library", id: nil).accessibilityIdentifier("playlist.library")
                    ForEach(playlists) { playlist in
                        Text(verbatim: "\u{a0}\u{a0}").type(.display).accessibilityHidden(true)
                        title(playlist.name, id: playlist.id)
                            .contextMenu {
                                Button("Rename", systemImage: "pencil") { actions.rename(playlist) }
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    actions.pendingDeletion = playlist
                                }
                            }
                            .accessibilityIdentifier("playlist.\(playlist.name)")
                    }
                }
                .padding(.vertical, Self.descenderRoom)
            }
            .contentMargins(.horizontal, Space.margin, for: .scrollContent)
            .scrollIndicators(.hidden)
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                        .frame(width: Space.margin)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: Space.margin)
                }
            }
            .padding(.vertical, -Self.descenderRoom)
            .onAppear { if selectedID != nil { proxy.scrollTo(selectedID, anchor: .center) } }
            .onChange(of: selectedID) { _, id in
                withAnimation(reduceMotion ? nil : .snappy) { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    private func title(_ name: String, id: Playlist.ID?) -> some View {
        let isSelected = selectedID == id
        return Button { onSelect(id) } label: {
            Text(isSelected ? selectedTitle ?? name : name).type(isSelected ? .display : .displaySmall)
                .lineLimit(1)
                .opacity(isSelected ? 1 : 0.5)
        }
        .buttonStyle(PlayerButtonStyle(dimsWhenDisabled: false))
        .accessibilityAddTraits(isSelected ? [.isHeader, .isSelected] : [])
        .id(id)
    }
}

/// Naming, renaming and deleting playlists.
@MainActor
@Observable
final class PlaylistActions {
    enum Naming: Equatable {
        case new, existing(Playlist.ID)
    }

    var naming: Naming?
    var name = ""
    var pendingDeletion: Playlist?

    func create() {
        name = ""
        naming = .new
    }

    func rename(_ playlist: Playlist) {
        name = playlist.name
        naming = .existing(playlist.id)
    }
}

extension View {
    func dialogs(for actions: PlaylistActions, songs: [Song], onCreate: @escaping (Playlist.ID) -> Void) -> some View {
        modifier(PlaylistDialogs(actions: actions, songs: songs, onCreate: onCreate))
    }
}

private struct PlaylistDialogs: ViewModifier {
    @Bindable var actions: PlaylistActions
    let songs: [Song]
    let onCreate: (Playlist.ID) -> Void
    private let audio = AudioPlayerManager.shared

    private var trimmedName: String { actions.name.trimmingCharacters(in: .whitespacesAndNewlines) }

    func body(content: Content) -> some View {
        content
            .alert(actions.naming == .new ? "New playlist" : "Rename playlist", isPresented: Binding(
                get: { actions.naming != nil }, set: { if !$0 { actions.naming = nil } }
            ), presenting: actions.naming) { naming in
                TextField("Name", text: $actions.name)
                Button(naming == .new ? "Create" : "Rename") { finish(naming) }
                    .disabled(trimmedName.isEmpty)
                Button("Cancel", role: .cancel) {}
            }
            .alert("Delete this playlist?", isPresented: Binding(
                get: { actions.pendingDeletion != nil }, set: { if !$0 { actions.pendingDeletion = nil } }
            ), presenting: actions.pendingDeletion) { playlist in
                Button("Delete", role: .destructive) {
                    audio.editPlaylists(songs: songs) { $0.delete(playlist.id) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { playlist in
                Text("“\(playlist.name)” will be removed. Its songs stay in your library.")
            }
    }

    private func finish(_ naming: PlaylistActions.Naming) {
        let name = trimmedName
        guard !name.isEmpty else { return }
        switch naming {
        case .new:
            onCreate(audio.playlists.create(named: name))
        case .existing(let id):
            audio.editPlaylists(songs: songs) { $0.rename(id, to: name) }
        }
    }
}
