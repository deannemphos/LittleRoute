import SwiftUI
import SwiftData
import UniformTypeIdentifiers

enum Route: Hashable {
    case library, queue, imported
    case contexts([PersistentIdentifier], selected: Bool)
    case playlistSongs(Playlist.ID)
}

/// Opens the system file picker for audio files from any page of a `RouteStack`.
@MainActor
@Observable
final class MusicPicker {
    var isPresented = false

    nonisolated init() {}
    func open() { isPresented = true }
}

extension EnvironmentValues {
    @Entry var musicPicker = MusicPicker()
}

/// The full-screen pages and the one file picker they share.
struct RouteStack<Root: View>: View {
    @Binding var path: [Route]
    /// False while a sheet covers this stack, which holds any alert until it closes.
    var showsProblems = true
    @ViewBuilder let root: Root
    private let audio = AudioPlayerManager.shared
    @Environment(\.modelContext) private var modelContext
    @Environment(\.modelStoreHealth) private var storeHealth
    @State private var picker = MusicPicker()

    private static var audioTypes: [UTType] {
        AudioPlayerManager.audioExtensions.compactMap { UTType(filenameExtension: $0) }
    }

    var body: some View {
        NavigationStack(path: $path) {
            root.navigationDestination(for: Route.self) { route in
                switch route {
                case .library: LibraryScreen(path: $path)
                case .queue: QueueScreen()
                case .imported: ImportedScreen(path: $path)
                case .contexts(let songs, let selected): ContextsScreen(songIDs: songs, selected: selected)
                case .playlistSongs(let id): PlaylistSongsScreen(playlistID: id)
                }
            }
        }
        .environment(\.musicPicker, picker)
        .fileImporter(isPresented: $picker.isPresented, allowedContentTypes: Self.audioTypes, allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                guard !storeHealth.isDegraded else { return }
                Task { await audio.importSongs(from: urls, modelContext: modelContext) }
            case .failure(let error):
                audio.reportLibraryProblem("Those files couldn't be opened. \(error.localizedDescription)")
            }
        }
        .alert(audio.playbackError == nil ? "Something went wrong" : "That song won't play", isPresented: Binding(
            get: { showsProblems && (audio.playbackError ?? audio.libraryProblem) != nil },
            set: { if !$0 { clearProblem() } }
        )) {
            Button("OK", action: clearProblem)
        } message: {
            Text(audio.playbackError ?? audio.libraryProblem ?? "")
        }
    }

    private func clearProblem() {
        audio.clearPlaybackError()
        audio.clearLibraryProblem()
    }
}

/// The library on its own, for Settings.
struct LibraryStack: View {
    @State private var path: [Route] = []

    var body: some View {
        RouteStack(path: $path) { LibraryScreen(path: $path) }
    }
}
