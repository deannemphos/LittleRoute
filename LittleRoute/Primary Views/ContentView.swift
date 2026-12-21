import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct ContentView: View {
    @Binding var idle: Bool
    private let audio = AudioPlayerManager.shared
    @Environment(\.modelContext) private var modelContext
    @Environment(\.modelStoreHealth) private var storeHealth
    @Environment(LocationHandler.self) private var location
    @Environment(ContextDetector.self) private var detector
    @AppStorage("adaptationEnabled") private var adaptationEnabled = false
    @AppStorage("contextLocked") private var contextLocked = false
    @State private var showQueue = false
    @State private var showLibrary = false
    @State private var showFileImporter = false
    @State private var showImportResult = false
    @State private var showMap = false
    @State private var showSettings = false

    private var covered: Bool { showQueue || showLibrary || showMap || showSettings || showFileImporter }

    private var canIdle: Bool {
        adaptationEnabled && !contextLocked && audio.hasLibrarySongs && audio.isPaused && !showMap && !showSettings
    }

    private var located: Bool {
        (adaptationEnabled && location.isAuthorized) || (PlaybackCoordinator.isTesting && detector.snapshot != nil)
    }

    var body: some View {
        screen
            .sensoryFeedback(.selection, trigger: covered) { _, opening in opening }
            .onChange(of: covered, initial: true) { _, covered in audio.setProgressVisible(!covered) }
            .task(id: canIdle) {
                idle = false
                guard canIdle else { return }
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                idle = true
            }
            .sheet(isPresented: $showQueue) { QueueView(audioManager: audio) }
            .sheet(isPresented: $showLibrary) { LibraryView() }
            .sheet(isPresented: $showSettings) { SettingsView(contextDetector: detector, locationHandler: location) }
            .fullScreenCover(isPresented: $showMap) { MapScreen(detector: detector, audio: audio) }
            .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.mp3], allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls):
                    Task {
                        await audio.importSongs(from: urls, modelContext: modelContext)
                        showImportResult = !showLibrary && audio.importReport != nil
                    }
                case .failure(let error):
                    audio.importReport = "The selected files could not be opened: \(error.localizedDescription)"
                    showImportResult = true
                }
            }
            .alert("LittleRoute", isPresented: Binding(
                get: { !covered && (audio.playbackError != nil || (showImportResult && audio.importReport != nil)) },
                set: { if !$0 { audio.clearPlaybackError(); showImportResult = false } }
            )) {
                Button("OK") {
                    if audio.playbackError == nil { audio.importReport = nil }
                    audio.clearPlaybackError()
                }
            } message: {
                Text(audio.playbackError ?? audio.importReport ?? "")
            }
    }

    @ViewBuilder
    private var screen: some View {
        if storeHealth.isDegraded {
            notice(title: "Your library can't be opened",
                   detail: "Nothing was deleted. Close LittleRoute and open it again.")
                .accessibilityIdentifier("libraryStoreWarning")
        } else if audio.hasLibrarySongs {
            player
        } else {
            PlayerScreen(context: .all, pose: .waiting, onSettings: { showSettings = true }) {
                BlankDisc()
            } deck: { height in
                NoteDeck(height: height) {
                    Text("Add your MP3s").type(.display).accessibilityAddTraits(.isHeader)
                } square: {
                    ActionSquare(icon: .add, label: "Choose MP3s from Files", primary: true) { showFileImporter = true }
                        .disabled(audio.isImporting)
                        .accessibilityIdentifier("firstImport")
                }
            }
        }
    }

    private func notice(title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        PlayerScreen(context: .all, pose: .waiting, onSettings: { showSettings = true }) {
            BlankDisc()
        } deck: { height in
            NoteDeck(height: height) {
                Text(title).type(.heading).accessibilityAddTraits(.isHeader)
                Text(detail).type(.body)
            } square: {
                Color.clear
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
    }

    private var player: some View {
        PlayerScreen(context: audio.currentContext, pose: .at(audio.currentContext),
                     onSettings: { showSettings = true }) {
            let spinning = !audio.isPaused && !covered
            if located {
                MapDisc(detector: detector, location: location.currentLocation, context: audio.currentContext,
                        song: audio.currentSong, spinning: spinning) { showMap = true }
            } else {
                BlankDisc(song: audio.currentSong, spinning: spinning, onLocate: locate)
                    .accessibilityAction(named: "Open map") { showMap = true }
            }
        } deck: { height in
            VStack(spacing: Space.s) {
                NowPlaying(audio: audio, title: audio.currentSong?.title ?? "No songs for this place",
                           artist: audio.currentSong.map { $0.artist ?? "Unknown artist" } ?? " ")
                    .disabled(audio.songQueue.isEmpty)
                Transport(audio: audio, height: height)
                    .disabled(audio.songQueue.isEmpty)
                SquareRow(height: Size.hit) {
                    IconButton(icon: .library, label: "Library", filled: true) { showLibrary = true }
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("openLibrary")
                    Color.clear.accessibilityHidden(true)
                    IconButton(icon: .queue, label: "Queue", filled: true) { showQueue = true }
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("openQueue")
                }
                .padding(.top, Space.s)
            }
        }
    }

    /// With access refused only iOS Settings can help; the map screen says so and links there.
    private func locate() {
        guard location.authorizationStatus != .denied, location.authorizationStatus != .restricted else {
            showMap = true
            return
        }
        contextLocked = false
        adaptationEnabled = true
        location.requestLocationAuthorization()
    }
}
