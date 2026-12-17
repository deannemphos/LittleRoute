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
    @Environment(\.dynamicTypeSize) private var typeSize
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
            if theme == .rally {
                RallyPaper()
            } else {
                Color.clear.background(theme.background).ignoresSafeArea()
            }
            GeometryReader { proxy in
                let diameter = max(112, min(300, proxy.size.width - 64, proxy.size.height - 412))
                ScrollView {
                    VStack(spacing: 10) {
                        discStack(diameter: diameter)
                        if audioManager.hasLibrarySongs {
                            if audioManager.songQueue.isEmpty {
                                noMatches
                            } else {
                                header
                                if effectsEnabled {
                                    AudioVisualizerView(isPlaying: !covered && !audioManager.isPaused,
                                                        tint: theme.accent, theme: theme)
                                }
                                PlaybackProgressView(audioManager: audioManager, theme: theme)
                                playbackControls
                            }
                        } else if !storeHealth.isDegraded {
                            emptyState
                        }
                        if audioManager.isImporting {
                            ProgressView("Importing songs", value: audioManager.importProgress)
                                .tint(theme == .rally ? Rally.accentText : nil)
                                .foregroundStyle(theme == .rally ? Rally.ink : Color.primary)
                            Button("Cancel Import") { audioManager.cancelImport() }
                                .modifier(ThemedSecondaryButton(theme: theme))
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
                    .foregroundStyle(theme == .rally ? Rally.ink : Color.primary)
                    .background {
                        if theme == .rally {
                            Rectangle().fill(Rally.card)
                                .overlay(alignment: .top) { Rectangle().fill(Rally.liveryStripe).frame(height: 4) }
                                .ignoresSafeArea()
                        } else {
                            Rectangle().fill(.regularMaterial)
                        }
                    }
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
        .tint(theme == .rally ? Rally.accentText : nil)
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

    private var queuePosition: Int? {
        guard let current = audioManager.currentSong?.persistentModelID else { return nil }
        return audioManager.songQueue.firstIndex { $0.persistentModelID == current }.map { $0 + 1 }
    }

    private var header: some View {
        VStack(spacing: 6) {
            if theme == .rally, let queuePosition {
                RallyPlate {
                    Text("No. \(queuePosition)").themedFont(.plate, theme: theme)
                }
                .rotationEffect(.degrees(-3))
                .accessibilityLabel("Track \(queuePosition) of \(audioManager.songQueue.count)")
            }
            Text(audioManager.currentSong?.title ?? "Choose a song")
                .themedFont(.songTitle, theme: theme)
                .foregroundStyle(theme == .rally ? Rally.ink : Color.primary)
                .lineLimit(2)
                .accessibilityAddTraits(.isHeader)
            Text(audioManager.currentSong?.artist ?? "Unknown Artist")
                .themedFont(.songArtist, theme: theme)
                .lineLimit(2)
                .foregroundStyle(theme.secondaryText)
        }
    }

    @ViewBuilder
    private var noMatches: some View {
        Text("No matches for this area")
            .themedFont(theme == .rally ? .songTitle : .cardTitle, theme: theme)
            .foregroundStyle(theme == .rally ? Rally.ink : Color.primary)
        if theme == .rally {
            Button("Choose Music") { showLibrary = true }.buttonStyle(RallyPillButtonStyle(isActive: true))
        } else {
            Button("Choose Music") { showLibrary = true }.buttonStyle(.borderedProminent)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if theme == .rally {
            VStack(spacing: 12) {
                Text("Your music, wherever you go.")
                    .themedFont(.songTitle, theme: theme)
                    .foregroundStyle(Rally.ink)
                Text("Import MP3s from Files. Listen manually or let nearby places choose your soundtrack.")
                    .foregroundStyle(theme.secondaryText)
                ZStack {
                    Image(systemName: "hand.point.down.fill").foregroundStyle(Rally.bubblegum)
                    Image(systemName: "hand.point.down").foregroundStyle(Rally.printInk)
                }
                .themedFont(.emptyStateGlyph, theme: theme)
                .rotationEffect(.degrees(-12))
                .accessibilityHidden(true)
                Button { showFileImporter = true } label: {
                    Text("Import Music").themedFont(.displayHeadline, theme: theme)
                }
                .buttonStyle(RallyStartButtonStyle())
                .disabled(audioManager.isImporting)
                .accessibilityIdentifier("firstImport")
            }
        } else {
            Text("Your music, wherever you go.").font(.title2.bold())
            Text("Import MP3s from Files. Listen manually or let nearby places choose your soundtrack.")
                .foregroundStyle(theme.secondaryText)
            Button("Import Music") { showFileImporter = true }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(audioManager.isImporting)
                .accessibilityIdentifier("firstImport")
        }
    }

    private var showsZoneMap: Bool {
        adaptationEnabled && !contextLocked && contextDetector.snapshot != nil && !covered
    }

    private var labelIcon: String {
        if adaptationEnabled && contextLocked { return "lock.fill" }
        if !adaptationEnabled || locationHandler.locationMessage != nil { return "location.slash" }
        return audioManager.currentContext.iconName
    }

    private var labelStatus: String {
        if !adaptationEnabled { return "Location off" }
        if contextLocked { return "Locked to \(audioManager.currentContext.displayName)" }
        if idle { return "Adaptation paused" }
        if locationHandler.locationMessage != nil { return "Check location" }
        return "Finding zones…"
    }

    private func discStack(diameter: CGFloat) -> some View {
        Button { showExpandedMap = true } label: {
            TurntableView(audioManager: audioManager, contextDetector: contextDetector, diameter: diameter,
                          theme: theme, showsMap: showsZoneMap, locationHandler: locationHandler,
                          labelIcon: labelIcon, labelStatus: labelStatus, queuePosition: queuePosition)
                .padding(.vertical, 6)
        }
        .buttonStyle(PlayerButtonStyle())
        .accessibilityLabel("Expand Map")
        .accessibilityIdentifier("expandContextMap")
    }

    private var playbackControls: some View {
        HStack(spacing: 22) {
            Button { transportTap += 1; audioManager.previous() } label: { Image(systemName: "backward.fill") }
                .buttonStyle(transportStyle(size: 60, rallyFill: Rally.marigold, rallyGlyph: Rally.printInk, y2kTint: Y2K.purple))
                .accessibilityLabel("Previous song")
            Button { transportTap += 1; audioManager.musicPlayPause() } label: {
                Image(systemName: audioManager.isPaused ? "play.fill" : "pause.fill")
            }
            .buttonStyle(transportStyle(size: 80, rallyFill: Rally.rosso, rallyGlyph: Rally.cream, y2kTint: Y2K.pink))
            .accessibilityLabel(audioManager.isPaused ? "Play" : "Pause")
            Button { transportTap += 1; audioManager.skip() } label: { Image(systemName: "forward.fill") }
                .buttonStyle(transportStyle(size: 60, rallyFill: Rally.marigold, rallyGlyph: Rally.printInk, y2kTint: Y2K.purple))
                .accessibilityLabel("Next song")
        }
        .padding(.vertical, 4)
        .disabled(audioManager.songQueue.isEmpty)
        .sensoryFeedback(.impact(weight: .light), trigger: transportTap)
    }

    private func transportStyle(size: CGFloat, rallyFill: Color, rallyGlyph: Color, y2kTint: Color) -> AnyButtonStyle {
        guard theme == .rally else { return AnyButtonStyle(ThemedRoundButtonStyle(theme: theme, size: size, tint: y2kTint)) }
        return AnyButtonStyle(RallyDiscButtonStyle(size: size, fill: rallyFill, glyph: rallyGlyph))
    }

    @ViewBuilder
    private var secondaryControls: some View {
        if theme == .rally {
            rallySecondaryControls
        } else {
            classicSecondaryControls
        }
    }

    private var classicSecondaryControls: some View {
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
                    Image(systemName: repeatSymbol)
                        .opacity(audioManager.repeatLabel == "Repeat Off" ? 0.5 : 1)
                }
                .accessibilityLabel(audioManager.repeatLabel)
                .sensoryFeedback(.selection, trigger: audioManager.repeatLabel)
            }
        }
        .buttonStyle(PlayerButtonStyle())
    }

    private var rallySecondaryControls: some View {
        let hasQueue = !audioManager.songQueue.isEmpty
        let repeatOn = audioManager.repeatLabel != "Repeat Off"
        return ViewThatFits(in: .horizontal) {
            rallyPills(hasQueue: hasQueue, repeatOn: repeatOn, showsText: true)
            rallyPills(hasQueue: hasQueue, repeatOn: repeatOn, showsText: false)
        }
    }

    private func rallyPills(hasQueue: Bool, repeatOn: Bool, showsText: Bool) -> some View {
        HStack(spacing: 12) {
            if hasQueue {
                Button { audioManager.toggleShuffle() } label: {
                    pillLabel("Shuffle", symbol: "shuffle", showsText: showsText)
                }
                .buttonStyle(RallyPillButtonStyle(isActive: audioManager.isShuffled))
                .accessibilityLabel("Shuffle")
                .accessibilityValue(audioManager.isShuffled ? "On" : "Off")
                .sensoryFeedback(.selection, trigger: audioManager.isShuffled)
            }
            Button { queueDrawerOpen = true } label: {
                pillLabel("Queue", symbol: "list.bullet", showsText: showsText)
            }
            .buttonStyle(RallyPillButtonStyle())
            .accessibilityLabel("Queue")
            .accessibilityIdentifier("openQueue")
            if hasQueue {
                Button { audioManager.cycleRepeatMode() } label: {
                    pillLabel(audioManager.repeatLabel == "Repeat One" ? "Repeat 1" : "Repeat",
                              symbol: repeatSymbol, showsText: showsText)
                }
                .buttonStyle(RallyPillButtonStyle(isActive: repeatOn))
                .accessibilityLabel(audioManager.repeatLabel)
                .sensoryFeedback(.selection, trigger: audioManager.repeatLabel)
            }
        }
        .fixedSize()
    }

    @ViewBuilder
    private func pillLabel(_ title: String, symbol: String, showsText: Bool) -> some View {
        if showsText {
            Label(title.uppercased(), systemImage: symbol)
        } else {
            Image(systemName: symbol)
        }
    }

    private var repeatSymbol: String {
        audioManager.repeatLabel == "Repeat One" ? "repeat.1" : "repeat"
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

    private var contextSymbol: String {
        contextLocked && adaptationEnabled ? "lock.fill" : "location"
    }

    @ViewBuilder
    private var contextButton: some View {
        if theme == .rally {
            Button { showDetails = true } label: {
                HStack(spacing: 10) {
                    RallyPlate {
                        Image(systemName: contextSymbol).themedFont(.controlGlyph, theme: theme)
                    }
                    .accessibilityHidden(true)
                    Text(contextSummary)
                        .themedFont(.contextLabel, theme: theme)
                        .foregroundStyle(Rally.ink)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up")
                        .themedFont(.disclosureGlyph, theme: theme)
                        .foregroundStyle(Rally.ink)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 52)
                .rallyMisprint(RoundedRectangle(cornerRadius: 10), fill: Rally.dune)
                .overlay(alignment: .top) {
                    Rectangle().fill(Rally.liveryStripe).frame(height: 4).padding(.horizontal, 14).offset(y: 2.5)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PlayerButtonStyle())
            .accessibilityLabel(contextSummary)
            .accessibilityIdentifier("musicDetails")
            .padding(.top, 6)
        } else {
            Button { showDetails = true } label: {
                HStack {
                    Label(contextSummary, systemImage: contextSymbol)
                    Image(systemName: "chevron.up").font(.caption).accessibilityHidden(true)
                }
            }
            .font(.subheadline)
            .buttonStyle(PlayerButtonStyle())
            .accessibilityIdentifier("musicDetails")
        }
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
                .rallyRows(theme)
            }
            .rallyForm(theme)
            .navigationTitle("Why This Music?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { showDetails = false } }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private var topBar: some View {
        if theme == .rally {
            rallyTopBar
        } else {
            classicTopBar
        }
    }

    private var classicTopBar: some View {
        HStack {
            libraryButton
            importButton
            Spacer()
            Text("LittleRoute").font(.headline).foregroundStyle(theme.titleStyle)
                .lineLimit(1).minimumScaleFactor(0.75)
            Spacer()
            settingsButton
        }
        .buttonStyle(PlayerButtonStyle())
        .padding(.horizontal)
        .background(.regularMaterial)
    }

    private var rallyTopBar: some View {
        HStack(spacing: 10) {
            libraryButton
            importButton
            Spacer(minLength: 4)
            VStack(spacing: 2) {
                Text("LittleRoute")
                    .themedFont(.wordmark, theme: theme)
                    .foregroundStyle(Rally.rosso)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .rallyMisprintText()
                Rectangle().fill(Rally.liveryStripe)
                    .frame(height: 5)
                    .overlay(Rectangle().strokeBorder(Rally.ink, lineWidth: 1))
                    .accessibilityHidden(true)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            settingsButton
        }
        .buttonStyle(RallyBadgeButtonStyle())
        .padding(.horizontal)
        .padding(.vertical, 6)
    }

    private var libraryButton: some View {
        Button { showLibrary = true } label: {
            Image(systemName: "music.note.list")
        }
        .accessibilityLabel("Music library")
        .accessibilityIdentifier("openLibrary")
    }

    private var importButton: some View {
        Button { showFileImporter = true } label: {
            Image(systemName: "plus")
        }
        .accessibilityLabel("Import songs")
        .disabled(storeHealth.isDegraded || audioManager.isImporting)
    }

    private var settingsButton: some View {
        Button { showSettings = true } label: {
            Image(systemName: "gearshape")
        }
        .accessibilityLabel("Settings")
        .accessibilityIdentifier("openSettings")
    }
}

struct AnyButtonStyle: ButtonStyle {
    private let make: (Configuration) -> AnyView

    init<S: ButtonStyle>(_ style: S) {
        make = { AnyView(style.makeBody(configuration: $0)) }
    }

    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}

private struct ThemedSecondaryButton: ViewModifier {
    let theme: AppTheme

    func body(content: Content) -> some View {
        if theme == .rally {
            content.buttonStyle(RallyPillButtonStyle())
        } else {
            content
        }
    }
}

private struct RallyStartButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Rally.cream)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 28)
            .padding(.vertical, 14)
            .frame(minHeight: 44)
            .rallyMisprint(RoundedRectangle(cornerRadius: 14), fill: Rally.rosso, outline: 3,
                           registration: configuration.isPressed ? 0.3 : 1.4)
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(Rectangle())
            .modifier(RallySquash(pressed: configuration.isPressed))
    }
}
