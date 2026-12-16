import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import UIKit

struct ContentView: View {
    @Binding var idle: Bool
    private let audioManager = AudioPlayerManager.shared
    @Environment(\.modelContext) private var modelContext
    @Environment(\.modelStoreHealth) private var storeHealth
    @Environment(\.openURL) private var openURL
    @Environment(LocationHandler.self) private var locationHandler
    @Environment(ContextDetector.self) private var contextDetector
    @State private var queueDrawerOpen = false
    @State private var showLibrary = false
    @State private var showFileImporter = false
    @State private var showImportResult = false
    @State private var showExpandedMap = false
    @State private var showSettings = false
    @AppStorage(AppTheme.storageKey) private var themeRaw = AppTheme.minimal.rawValue
    @AppStorage("adaptationEnabled") private var adaptationEnabled = false
    @AppStorage("contextLocked") private var contextLocked = false
    @Environment(\.effectsEnabled) private var effectsEnabled
    @State private var showDetails = false
    @State private var transportTap = 0

    private var theme: AppTheme { AppTheme.current(from: themeRaw) }
    private var covered: Bool {
        queueDrawerOpen || showLibrary || showExpandedMap || showSettings || showDetails || showFileImporter
    }

    private var canIdle: Bool {
        adaptationEnabled && !contextLocked && audioManager.hasLibrarySongs && audioManager.isPaused
            && !showExpandedMap && !showDetails && !showSettings
    }

    var body: some View {
        ZStack {
            Color.clear.background(theme.background).ignoresSafeArea()
            GeometryReader { proxy in
                let diameter = max(112, min(300, proxy.size.width - 64, proxy.size.height - 412))
                ScrollView {
                    VStack(spacing: 10) {
                        discStack(diameter: diameter)
                        if audioManager.hasLibrarySongs {
                            if audioManager.songQueue.isEmpty {
                                Text("No matches for this area").font(.headline)
                                Button("Choose Music") { showLibrary = true }.buttonStyle(.borderedProminent)
                            } else {
                                header
                                if effectsEnabled {
                                    AudioVisualizerView(isPlaying: !covered && !audioManager.isPaused, tint: theme.accent)
                                }
                                PlaybackProgressView(audioManager: audioManager)
                                playbackControls
                            }
                        } else if !storeHealth.isDegraded {
                            Text("Your music, wherever you go.").font(.title2.bold())
                            Text("Import MP3s from Files. Listen manually or let nearby places choose your soundtrack.")
                                .foregroundStyle(theme.secondaryText)
                            Button("Import Music") { showFileImporter = true }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.large)
                                .disabled(audioManager.isImporting)
                                .accessibilityIdentifier("firstImport")
                        }
                        if audioManager.isImporting {
                            ProgressView("Importing songs", value: audioManager.importProgress)
                            Button("Cancel Import") { audioManager.cancelImport() }
                        }
                        secondaryControls
                        contextButton
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 400)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .safeAreaInset(edge: .top) { topBar }
            .environment(\.effectsEnabled, effectsEnabled && !covered)
            .accessibilityHidden(covered)
            .allowsHitTesting(!covered)
            QueueDrawerView(audioManager: audioManager, isOpen: $queueDrawerOpen)
                .accessibilityHidden(covered && !queueDrawerOpen)
                .allowsHitTesting(!covered || queueDrawerOpen)
        }
        .safeAreaInset(edge: .bottom) {
            if storeHealth.isDegraded {
                Label("Your library could not be opened. Importing and editing are unavailable; your saved library has not been deleted. Close and reopen LittleRoute to retry.", systemImage: "externaldrive.badge.exclamationmark")
                    .font(.callout).padding().frame(maxWidth: .infinity, alignment: .leading)
                    .background(.regularMaterial)
                    .accessibilityIdentifier("libraryStoreWarning")
                    .accessibilityHidden(covered)
            }
        }
        .onChange(of: covered, initial: true) { _, covered in
            audioManager.setProgressVisible(!covered)
        }
        .task(id: canIdle) {
            idle = false
            guard canIdle else { return }
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
            idle = true
        }
        .sheet(isPresented: $showLibrary) { LibraryView() }
        .sheet(isPresented: $showDetails) { details }
        .sheet(isPresented: $showSettings) {
            SettingsView(contextDetector: contextDetector, locationHandler: locationHandler)
        }
        .fullScreenCover(isPresented: $showExpandedMap) {
            ExpandedContextMap(contextDetector: contextDetector, audioManager: audioManager)
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.mp3], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                Task {
                    await audioManager.importSongs(from: urls, modelContext: modelContext)
                    showImportResult = !showLibrary && audioManager.importReport != nil
                }
            case .failure(let error):
                audioManager.importReport = "The selected files could not be opened: \(error.localizedDescription)"
                showImportResult = true
            }
        }
        .alert("LittleRoute", isPresented: Binding(
            get: { !covered && (audioManager.playbackError != nil || (showImportResult && audioManager.importReport != nil)) },
            set: { if !$0 { audioManager.clearPlaybackError(); showImportResult = false } }
        )) {
            if audioManager.playbackError == nil {
                if !audioManager.lastImportedNames.isEmpty && audioManager.isPaused && !audioManager.songQueue.isEmpty {
                    Button("Play Now") { audioManager.importReport = nil; audioManager.musicPlayPause() }
                }
                Button("Open Library") { showLibrary = true }
            }
            Button("Done", role: .cancel) {
                if audioManager.playbackError == nil { audioManager.importReport = nil }
                audioManager.clearPlaybackError()
            }
        } message: {
            Text(audioManager.playbackError ?? audioManager.importReport ?? "")
        }
    }

    private var header: some View {
        VStack(spacing: 4) {
            Text(audioManager.currentSong?.title ?? "Choose a song")
                .font(.title2.bold()).lineLimit(2)
                .accessibilityAddTraits(.isHeader)
            Text(audioManager.currentSong?.artist ?? "Unknown Artist")
                .font(.subheadline).lineLimit(2)
                .foregroundStyle(theme.secondaryText)
        }
    }

    private func discStack(diameter: CGFloat) -> some View {
        Button { showExpandedMap = true } label: {
            ZStack(alignment: .bottomTrailing) {
                SpinningAlbumView(audioManager: audioManager, diameter: diameter)
                    .overlay {
                        if adaptationEnabled && !contextLocked && contextDetector.snapshot != nil && !covered {
                            ZonePreview(contextDetector: contextDetector)
                                .frame(width: diameter * 0.8, height: diameter * 0.8)
                                .clipShape(Circle())
                        }
                    }
                Image(systemName: "map.fill")
                    .frame(width: 44, height: 44)
                    .background(.regularMaterial, in: Circle())
            }
        }
        .buttonStyle(PlayerButtonStyle())
        .accessibilityLabel("Expand Map")
        .accessibilityIdentifier("expandContextMap")
    }

    private var playbackControls: some View {
        HStack(spacing: 22) {
            Button { transportTap += 1; audioManager.previous() } label: { Image(systemName: "backward.fill") }
                .buttonStyle(ThemedRoundButtonStyle(theme: theme, size: 60, tint: Y2K.purple))
                .accessibilityLabel("Previous song")
            Button { transportTap += 1; audioManager.musicPlayPause() } label: {
                Image(systemName: audioManager.isPaused ? "play.fill" : "pause.fill")
            }
            .buttonStyle(ThemedRoundButtonStyle(theme: theme, size: 80, tint: Y2K.pink))
            .accessibilityLabel(audioManager.isPaused ? "Play" : "Pause")
            Button { transportTap += 1; audioManager.skip() } label: { Image(systemName: "forward.fill") }
                .buttonStyle(ThemedRoundButtonStyle(theme: theme, size: 60, tint: Y2K.purple))
                .accessibilityLabel("Next song")
        }
        .disabled(audioManager.songQueue.isEmpty)
        .sensoryFeedback(.impact(weight: .light), trigger: transportTap)
    }

    private var secondaryControls: some View {
        HStack(spacing: 22) {
            if !audioManager.songQueue.isEmpty {
                Button { audioManager.toggleShuffle() } label: {
                    Image(systemName: "shuffle")
                        .frame(width: 44, height: 44)
                        .background(.primary.opacity(audioManager.isShuffled ? 0.14 : 0), in: Circle())
                }
                .accessibilityLabel("Shuffle")
                .accessibilityValue(audioManager.isShuffled ? "On" : "Off")
                .sensoryFeedback(.selection, trigger: audioManager.isShuffled)
            }
            Button { queueDrawerOpen = true } label: { Label("Queue", systemImage: "list.bullet") }
                .accessibilityIdentifier("openQueue")
            if !audioManager.songQueue.isEmpty {
                Button { audioManager.cycleRepeatMode() } label: {
                    Image(systemName: audioManager.repeatLabel == "Repeat One" ? "repeat.1" : "repeat")
                        .opacity(audioManager.repeatLabel == "Repeat Off" ? 0.5 : 1)
                }
                .accessibilityLabel(audioManager.repeatLabel)
                .sensoryFeedback(.selection, trigger: audioManager.repeatLabel)
            }
        }
        .buttonStyle(PlayerButtonStyle())
    }

    private var contextSummary: String {
        if !adaptationEnabled { return "How location works" }
        if contextLocked { return "Context locked" }
        if idle { return "Adaptation paused" }
        if locationHandler.locationMessage != nil { return "Check location" }
        if audioManager.isKeepingPreviousQueue { return "Keeping your previous queue" }
        if let candidate = contextDetector.candidateContext { return "Entering \(candidate.displayName)…" }
        if audioManager.queueSource == .all { return "Using fallback music" }
        return audioManager.currentContext.displayName
    }

    private var contextButton: some View {
        Button { showDetails = true } label: {
            HStack {
                Label(contextSummary, systemImage: contextLocked && adaptationEnabled ? "lock.fill" : "location")
                Image(systemName: "chevron.up").font(.caption).accessibilityHidden(true)
            }
        }
        .font(.subheadline)
        .buttonStyle(PlayerButtonStyle())
        .accessibilityIdentifier("musicDetails")
    }

    private var details: some View {
        NavigationStack {
            Form {
                if adaptationEnabled {
                    Toggle("Lock Current Context", isOn: $contextLocked)
                    if let message = locationHandler.locationMessage {
                        Text(message)
                        Button("Open Location Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                    }
                    if !contextLocked {
                        ContextStatusView(contextDetector: contextDetector, audioManager: audioManager)
                    }
                } else {
                    Text("Tag songs in My Music. LittleRoute can switch queues when you settle into a new place, like a park or gym. Background adaptation is optional.")
                    Button("Enable Location Adaptation") {
                        contextLocked = false
                        adaptationEnabled = true
                    }
                    .disabled(!audioManager.hasLibrarySongs || storeHealth.isDegraded)
                    if !audioManager.hasLibrarySongs { Text("Import music first to enable adaptation.") }
                }
                LabeledContent("Songs in queue", value: audioManager.songQueue.count.formatted())
            }
            .navigationTitle("Why This Music?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { showDetails = false } }
        }
        .presentationDetents([.medium, .large])
    }

    private var topBar: some View {
        HStack {
            Button { showLibrary = true } label: {
                Image(systemName: "music.note.list")
            }
            .accessibilityLabel("Music library")
            .accessibilityIdentifier("openLibrary")
            Button { showFileImporter = true } label: {
                Image(systemName: "plus.circle")
            }
            .accessibilityLabel("Import songs")
            .disabled(storeHealth.isDegraded || audioManager.isImporting)
            Spacer()
            Text("LittleRoute").font(.headline).foregroundStyle(theme.titleStyle)
                .lineLimit(1).minimumScaleFactor(0.75)
            Spacer()
            Button { showSettings = true } label: {
                Image(systemName: "gearshape")
            }
            .accessibilityLabel("Settings")
            .accessibilityIdentifier("openSettings")
        }
        .buttonStyle(PlayerButtonStyle())
        .padding(.horizontal)
        .background(.regularMaterial)
    }
}
