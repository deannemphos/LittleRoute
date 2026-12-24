import SwiftUI
import SwiftData

struct ContentView: View {
    @Binding var idle: Bool
    private let audio = AudioPlayerManager.shared
    @Environment(\.modelContext) private var modelContext
    @Environment(\.modelStoreHealth) private var storeHealth
    @Environment(LocationHandler.self) private var location
    @Environment(ContextDetector.self) private var detector
    @AppStorage(SettingsKey.adaptationEnabled) private var adaptationEnabled = false
    @AppStorage(ContextHold.key) private var contextLocked = false
    @State private var path: [Route] = []
    @State private var showMap = false
    @State private var showSettings = false
    @State private var scrub = Scrub()
    @State private var libraryIsEmpty = false
    @State private var launch: Launch = ProcessInfo.processInfo.arguments.contains("--loading-screen") ? .loading
        : PlaybackCoordinator.isTesting ? .done : .waiting
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Launch { case waiting, loading, done }

    private var isReady: Bool { storeHealth.isDegraded || audio.hasLibrarySongs || libraryIsEmpty }
    private var isLaunching: Bool { launch == .loading || (launch == .waiting && !isReady) }
    private var held: Bool { adaptationEnabled && contextLocked }

    private var covered: Bool { !path.isEmpty || showMap || showSettings }

    private var canIdle: Bool {
        adaptationEnabled && !contextLocked && audio.hasLibrarySongs && audio.isPaused && !showMap && !showSettings
    }

    private var located: Bool {
        (adaptationEnabled && location.isAuthorized) || (PlaybackCoordinator.isTesting && detector.snapshot != nil)
    }

    var body: some View {
        RouteStack(path: $path, showsProblems: !showMap && !showSettings) { screen.toolbarVisibility(.hidden, for: .navigationBar) }
            .sensoryFeedback(.selection, trigger: covered) { _, opening in opening }
            .onChange(of: covered, initial: true) { _, covered in audio.setProgressVisible(!covered) }
            .onChange(of: contextLocked) { _, locked in if !locked { Walkthrough.unlocked() } }
            .onChange(of: audio.importSession?.isFinished) { showFirstResults() }
            .task(id: canIdle) {
                idle = false
                guard canIdle else { return }
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                idle = true
            }
            .sheet(isPresented: $showSettings) { SettingsView(contextDetector: detector, locationHandler: location) }
            .fullScreenCover(isPresented: $showMap) { MapScreen(detector: detector, audio: audio) }
            .overlay { loadingScreen }
            .task { await finishLaunching() }
    }

    /// Closes like a bubble in the library, shrinking away to show the first screen.
    private var loadingScreen: some View {
        GeometryReader { proxy in
            if isLaunching {
                ZStack {
                    Palette.paper.ground.ignoresSafeArea()
                    if launch == .loading { LoadingScreen() }
                }
                .transition(reduceMotion ? .identity : .bubble(
                    from: CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2), radius: 0))
            }
        }
    }

    private func finishLaunching() async {
        do {
            if launch == .waiting {
                libraryIsEmpty = try modelContext.fetchCount(FetchDescriptor<Song>()) == 0
                try await Task.sleep(for: .seconds(LoadingScreen.patience))
                launch = isReady ? .done : .loading
            }
            guard launch == .loading else { return }
            for _ in 0..<LoadingScreen.mostHops {
                try await Task.sleep(for: .seconds(LoadingScreen.hop))
                if isReady { break }
            }
        } catch {}
        withAnimation(reduceMotion ? nil : Motion.bubble) { launch = .done }
    }

    /// The first import ends on its results. Later ones wait in the library's bar.
    private func showFirstResults() {
        guard let session = audio.importSession, session.isFirst, session.isFinished,
              path.isEmpty, !showSettings else { return }
        path = session.added.isEmpty ? [.imported] : [.library, .imported]
    }

    @ViewBuilder
    private var screen: some View {
        if storeHealth.isDegraded {
            notice(title: "Your library can't be opened",
                   detail: "Nothing was deleted. Close LittleRoute and open it again.")
                .accessibilityIdentifier("libraryStoreWarning")
        } else if audio.hasLibrarySongs {
            player
        } else if let session = audio.importSession, !session.isFinished {
            ImportScreen(session: session, onStop: audio.cancelImport)
        } else {
            WelcomeScreen { showSettings = true }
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
        PlayerScreen(context: audio.currentContext, pose: located ? nil : .at(audio.currentContext),
                     onSettings: { showSettings = true }, onRelease: held ? { ContextHold.release() } : nil) {
            let spinning = !audio.isPaused && !covered
            let ring = SongRing(audio: audio, scrub: scrub)
            if located {
                MapDisc(detector: detector, location: location.currentLocation, context: audio.currentContext,
                        song: audio.currentSong, spinning: spinning, ring: ring, action: openMap)
            } else {
                BlankDisc(song: audio.currentSong, spinning: spinning, ring: ring, onLocate: locate)
                    .accessibilityAction(named: "Open map", openMap)
            }
        } deck: { height in
            VStack(spacing: 0) {
                if height == nil { tip }
                controls(height)
            }
            .overlay(alignment: .bottom) { if height != nil { tip } }
        }
    }

    /// Takes the space above the controls, or covers them until closed where large text leaves none.
    @ViewBuilder
    private var tip: some View {
        if Walkthrough.isEnabled && !isLaunching && !showMap && !showSettings {
            switch Walkthrough.playerTip(located: located, canLocate: !locationRefused, locked: held) {
            case .locate: TipCard(tip: LocateTip())
            case .map: TipCard(tip: MapTip())
            case .hold: TipCard(tip: HoldTip())
            case nil: EmptyView()
            }
        }
    }

    private func controls(_ height: CGFloat?) -> some View {
        VStack(spacing: Space.s) {
            NowPlaying(audio: audio, scrub: scrub, title: audio.currentSong?.title ?? "No songs for this place",
                       artist: audio.currentSong.map { $0.artist ?? "Unknown artist" } ?? " ")
                .disabled(audio.songQueue.isEmpty)
            Transport(audio: audio, height: height)
                .disabled(audio.songQueue.isEmpty)
            SquareRow(height: Size.hit) {
                IconButton(icon: .queue, label: "Queue", filled: true) { path = [.queue] }
                    .offset(x: -Space.l)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("openQueue")
                Color.clear.accessibilityHidden(true)
                IconButton(icon: .library, label: "Library", filled: true) { path = [.library] }
                    .offset(x: Space.l)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("openLibrary")
            }
        }
    }

    private var locationRefused: Bool {
        location.authorizationStatus == .denied || location.authorizationStatus == .restricted
    }

    private func openMap() {
        Walkthrough.performed(MapTip())
        showMap = true
    }

    /// With access refused only iOS Settings can help; the map screen says so and links there.
    private func locate() {
        guard !locationRefused else {
            showMap = true
            return
        }
        Walkthrough.performed(LocateTip())
        ContextHold.release()
        adaptationEnabled = true
        location.requestLocationAuthorization()
    }
}
