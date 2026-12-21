import SwiftUI
import SwiftData
import UniformTypeIdentifiers

enum Route: Hashable {
    case library, queue, imported
    case contexts([PersistentIdentifier], selected: Bool)
}

/// Opens the system file picker for MP3s from any page of a `RouteStack`.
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
    @ViewBuilder let root: Root
    private let audio = AudioPlayerManager.shared
    @Environment(\.modelContext) private var modelContext
    @Environment(\.modelStoreHealth) private var storeHealth
    @State private var picker = MusicPicker()

    var body: some View {
        NavigationStack(path: $path) {
            root.navigationDestination(for: Route.self) { route in
                switch route {
                case .library: LibraryScreen(path: $path)
                case .queue: QueueScreen()
                case .imported: ImportedScreen(path: $path)
                case .contexts(let songs, let selected): ContextsScreen(songIDs: songs, selected: selected)
                }
            }
        }
        .environment(\.musicPicker, picker)
        .fileImporter(isPresented: $picker.isPresented, allowedContentTypes: [.mp3], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                guard !storeHealth.isDegraded else { return }
                Task { await audio.importSongs(from: urls, modelContext: modelContext) }
            case .failure(let error):
                audio.reportLibraryProblem("Those files couldn't be opened. \(error.localizedDescription)")
            }
        }
    }
}

/// The library on its own, for Settings.
struct LibraryStack: View {
    @State private var path: [Route] = []

    var body: some View {
        RouteStack(path: $path) { LibraryScreen(path: $path) }
    }
}
