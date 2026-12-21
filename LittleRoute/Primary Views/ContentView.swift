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
    @AppStorage(AppTheme.storageKey) private var themeRaw = AppTheme.defaultTheme.rawValue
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
        player
        .sensoryFeedback(.selection, trigger: covered) { _, opening in opening }
        .preferredColorScheme(.light)
        .sheet(isPresented: $queueDrawerOpen) {
            QueueView(audioManager: audioManager, theme: theme)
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
        .tint(.black)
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

    private var player: some View {
        GeometryReader { proxy in
            let side = max(150, min(460, proxy.size.width - 40, proxy.size.height - 397))
            ScrollView {
                VStack(spacing: 14) {
                    topBar
                    cover(size: side)
                        .overlay(alignment: .bottomLeading) { contextBubble }
                        .padding(.bottom, 10)
                    Spacer(minLength: 0)
                    if storeHealth.isDegraded {
                        Text("Your library could not be opened. Importing and editing are unavailable. Your saved music has not been deleted. Reopen LittleRoute to retry.")
                            .accessibilityIdentifier("libraryStoreWarning")
                    } else if !audioManager.hasLibrarySongs {
                        Text("Your music, on the move.")
                            .font(.routeTitle).tracking(-1)
                        Text("Add MP3s from Files, then group them by place.")
                            .font(.subheadline.weight(.medium))
                        Button { showFileImporter = true } label: {
                            Label { Text("Import Music") } icon: { RouteIcon(.add, size: 18) }
                                .font(.headline).padding(.horizontal, 24).padding(.vertical, 15)
                                .background(.black, in: Capsule()).foregroundStyle(theme.paperColor)
                        }
                        .disabled(audioManager.isImporting)
                        .accessibilityIdentifier("firstImport")
                    } else if audioManager.songQueue.isEmpty {
                        Text("No matches for this area").font(.title2.bold())
                        Button("Choose Music") { showLibrary = true }.buttonStyle(.bordered)
                    } else {
                        track
                        transport
                        PlaybackProgressView(audioManager: audioManager)
                    }
                    if audioManager.isImporting {
                        ProgressView("Importing songs", value: audioManager.importProgress)
                        Button("Cancel Import") { audioManager.cancelImport() }
                    }
                    Spacer(minLength: 0)
                    footer
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460, minHeight: proxy.size.height - 16)
                .padding(.horizontal, 20).padding(.vertical, 8)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .buttonStyle(PlayerButtonStyle())
        .foregroundStyle(.black)
        .background(theme.paperColor.ignoresSafeArea())
    }

    private var topBar: some View {
        HStack(spacing: 0) {
            Text("LittleRoute")
                .font(.routeWordmark).tracking(-1.4).lineLimit(1).minimumScaleFactor(0.6)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            Menu {
                Picker("Theme", selection: Binding(get: { theme }, set: { themeRaw = $0.rawValue })) {
                    ForEach(AppTheme.allCases, id: \.self) { choice in
                        Text(choice.rawValue).tag(choice)
                    }
                }
            } label: {
                ZStack {
                    ForEach(Array(AppTheme.allCases.filter { $0 != theme }.enumerated()), id: \.element) { index, choice in
                        Circle().fill(choice.paperColor)
                            .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
                            .frame(width: 18, height: 18)
                            .offset(x: index == 0 ? 0 : (index == 1 ? -8 : 8), y: index == 0 ? -8 : 6)
                    }
                }
                .frame(width: 48, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Change theme").accessibilityValue(theme.rawValue)
            .accessibilityIdentifier("changeTheme")
            .sensoryFeedback(.selection, trigger: themeRaw)
            Button { showSettings = true } label: { RouteIcon(.settings) }
                .offset(y: 4)
                .accessibilityLabel("Settings").accessibilityIdentifier("openSettings")
        }
        .font(.title3.weight(.semibold))
    }

    private func cover(size: CGFloat) -> some View {
        let mapSize = size * 0.52
        return Button { showExpandedMap = true } label: {
            AlbumArtwork(song: audioManager.currentSong, size: size, theme: theme)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.34, style: .continuous))
                .overlay {
                    if contextDetector.snapshot != nil && !covered && !contextLocked {
                        ZonePreview(contextDetector: contextDetector, userLocation: locationHandler.currentLocation)
                            .frame(width: mapSize, height: mapSize)
                            .clipShape(RoundedRectangle(cornerRadius: mapSize * 0.2))
                            .overlay(RoundedRectangle(cornerRadius: mapSize * 0.2).strokeBorder(.white, lineWidth: 3))
                            .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
                    } else {
                        RouteIcon(.map, size: 26)
                            .frame(width: 54, height: 54)
                            .routeGlass(in: RoundedRectangle(cornerRadius: 12), tint: .white.opacity(0.7))
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    RouteIcon(.expand, size: 18)
                        .frame(width: 42, height: 42)
                        .routeGlass(in: Circle(), tint: .white.opacity(0.7))
                        .rotationEffect(.degrees(9))
                        .padding(.trailing, size * 0.035)
                        .padding(.bottom, size * 0.12)
                }
        }
        .buttonStyle(PlayerButtonStyle(pressedScale: 0.975))
        .accessibilityLabel("Expand Map")
        .accessibilityIdentifier("expandContextMap")
    }

    private var contextBubble: some View {
        Button { showDetails = true } label: {
            Label { Text(contextSummary) } icon: {
                RouteIcon(contextLocked && adaptationEnabled ? .lock : .location, size: 17)
            }
            .font(.subheadline.bold()).lineLimit(2)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .routeGlass(in: Capsule(), tint: (theme == .lemon ? AppTheme.lime : .lemon).paperColor.opacity(0.84))
        }
        .accessibilityIdentifier("musicDetails")
        .padding(.trailing, 60)
        .offset(y: 4)
    }

    private var track: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(audioManager.currentSong?.title ?? "Choose a song")
                .font(.routeTitle).tracking(-1.3).lineLimit(2)
                .minimumScaleFactor(0.75).accessibilityAddTraits(.isHeader)
            HStack {
                Text(audioManager.currentSong?.artist ?? "Unknown Artist")
                    .font(.headline).lineLimit(1).layoutPriority(1)
                Spacer(minLength: 6)
                if effectsEnabled && !audioManager.isPaused {
                    AudioVisualizerView(isPlaying: !covered, tint: .black, height: 16)
                        .frame(maxWidth: 105)
                }
            }
            .padding(.leading, 12)
        }
        .multilineTextAlignment(.leading)
    }

    private var transport: some View {
        HStack(spacing: 0) {
            Button { audioManager.toggleShuffle() } label: {
                RouteIcon(.shuffle).opacity(audioManager.isShuffled ? 1 : 0.5)
            }
            .accessibilityLabel("Shuffle").accessibilityValue(audioManager.isShuffled ? "On" : "Off")
            .sensoryFeedback(.selection, trigger: audioManager.isShuffled)
            .offset(y: 12)
            Spacer()
            Button { transportTap += 1; audioManager.previous() } label: {
                RouteIcon(.previous, size: 31)
                    .frame(width: 52, height: 52).routeGlass(in: Circle())
            }.accessibilityLabel("Previous song")
            Spacer()
            Button { transportTap += 1; audioManager.musicPlayPause() } label: {
                RouteIcon(audioManager.isPaused ? .play : .pause, size: 36)
                    .foregroundStyle(theme.paperColor)
                    .frame(width: 74, height: 74).background(.black, in: Circle())
            }.accessibilityLabel(audioManager.isPaused ? "Play" : "Pause")
                .offset(y: -6)
            Spacer()
            Button { transportTap += 1; audioManager.skip() } label: {
                RouteIcon(.next, size: 31)
                    .frame(width: 52, height: 52).routeGlass(in: Circle())
            }.accessibilityLabel("Next song")
            Spacer()
            Button { audioManager.cycleRepeatMode() } label: {
                RouteIcon(audioManager.repeatLabel == "Repeat One" ? .loopOne : .loop)
                    .opacity(audioManager.repeatLabel == "Repeat Off" ? 0.5 : 1)
            }
            .accessibilityLabel(audioManager.repeatLabel)
            .sensoryFeedback(.selection, trigger: audioManager.repeatLabel)
            .offset(y: 12)
        }
        .font(.title3.bold())
        .sensoryFeedback(.impact(weight: .light), trigger: transportTap)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button { showLibrary = true } label: {
                footerLabel("Library", icon: .library)
            }
                .accessibilityLabel("Music library").accessibilityIdentifier("openLibrary")
            Button { showFileImporter = true } label: {
                RouteIcon(.add, size: 16)
                    .frame(width: 32, height: 32)
                    .background(.black, in: Circle()).foregroundStyle(theme.paperColor)
            }
            .offset(y: -5)
            .accessibilityLabel("Import songs")
            .disabled(storeHealth.isDegraded || audioManager.isImporting)
            Button { queueDrawerOpen = true } label: {
                footerLabel("Queue", icon: .queue)
            }
                .accessibilityLabel("Queue").accessibilityIdentifier("openQueue")
        }
        .buttonStyle(PlayerButtonStyle(pressedScale: 0.95))
    }

    private func footerLabel(_ title: LocalizedStringKey, icon: RouteIcon.Mark) -> some View {
        let badge = RouteIcon(icon, size: 17)
            .foregroundStyle(theme.paperColor)
            .frame(width: 32, height: 32)
            .background(.black, in: Circle())
        let text = Text(title).font(.custom("Syne-Bold", size: 16, relativeTo: .headline))
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                if icon == .library { badge }
                text.fixedSize()
                if icon == .queue { badge }
            }
            VStack(spacing: 4) {
                badge
                text
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity, minHeight: 44)
        .routeGlass(in: Capsule())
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

    private var details: some View {
        NavigationStack {
            Form {
                Group {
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
                .paperRows(theme)
            }
            .paperForm(theme)
            .navigationTitle("Why This Music?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { showDetails = false } }
        }
        .presentationDetents([.medium, .large])
    }

}
