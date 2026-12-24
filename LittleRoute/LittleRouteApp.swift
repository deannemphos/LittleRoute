import SwiftUI
import SwiftData
import os

// Whether the library is saved to disk or only held in memory.
enum ModelStoreHealth {

    // Changes are saved.
    case onDisk

    // The store on disk could not be opened, so changes are lost on quit. `reason` is for logs.
    case inMemory(reason: String)

    var isDegraded: Bool {
        if case .inMemory = self { return true }
        return false
    }
}

private struct ModelStoreHealthKey: EnvironmentKey {
    static let defaultValue: ModelStoreHealth = .onDisk
}

extension EnvironmentValues {
    var modelStoreHealth: ModelStoreHealth {
        get { self[ModelStoreHealthKey.self] }
        set { self[ModelStoreHealthKey.self] = newValue }
    }
}

@main
struct LittleRouteApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(SettingsKey.adaptationEnabled) private var adaptationEnabled = false
    @AppStorage(SettingsKey.backgroundAdaptationEnabled) private var backgroundAdaptationEnabled = false
    @AppStorage(ContextHold.key) private var contextLocked = false
    @AppStorage(SettingsKey.lowEnergy) private var lowEnergy = false
    @AppStorage(Surface.glassKey) private var liquidGlass = false
    @AppStorage(SettingsKey.zoneDwell) private var dwell = 30.0
    @AppStorage(SettingsKey.musicTransition) private var transition = MusicTransition.fade
    @AppStorage(DebugMode.enabledKey) private var debugMode = false
    @AppStorage(DebugMode.contextKey) private var debugContext = ""
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var idle = false

    // MARK: - App-scoped services
    // Owned here so they live as long as the app.
    @State private var locationHandler: LocationHandler
    @State private var contextDetector: ContextDetector
    @State private var playbackCoordinator: PlaybackCoordinator
    #if DEBUG
    @State private var previewProvider: ContextPreviewProvider?
    #endif

    // MARK: - Persistence
    let sharedModelContainer: ModelContainer
    let storeHealth: ModelStoreHealth

    init() {
        SystemAppearance.start()
        PaperBars.install()
        Walkthrough.start()
        let (container, health) = Self.makeModelContainer()
        sharedModelContainer = container
        storeHealth = health
        let audio = AudioPlayerManager.shared
        if health.isDegraded {
            // Saving now would hide what is waiting to be converted once the library opens again.
            audio.history = ListeningHistory(store: nil)
            audio.playlists = PlaylistStore(store: nil)
        } else if PlaylistStore.isUnreadable(in: .standard) {
            audio.reportLibraryProblem("Your playlists can't be read. A copy is kept on this iPhone.")
        }

        let handler = LocationHandler()
        let detector: ContextDetector
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--zones-fixture") {
            let preview = ContextPreviewProvider()
            _previewProvider = State(initialValue: preview)
            detector = ContextDetector(poiProvider: preview, weatherProvider: nil)
        } else {
            _previewProvider = State(initialValue: nil)
            detector = ContextDetector(poiProvider: handler, weatherProvider: WeatherKitProvider())
        }
        #else
        detector = ContextDetector(poiProvider: handler, weatherProvider: WeatherKitProvider())
        #endif
        let coordinator = PlaybackCoordinator(detector: detector, audio: audio, location: handler,
                                              modelContext: container.mainContext, storeHealth: health)
        ShortcutActions.shared = ShortcutActions(coordinator: coordinator, audio: audio, location: handler,
                                                 modelContext: container.mainContext, storeHealth: health)
        #if DEBUG
        if SampleLibrary.isRequested {
            SampleLibrary.install(in: container.mainContext, audio: audio)
        }
        #endif
        _locationHandler = State(initialValue: handler)
        _contextDetector = State(initialValue: detector)
        _playbackCoordinator = State(initialValue: coordinator)
    }

    // Opens the library, or an empty in-memory store if that fails.
    // The failed store is left on disk so it can still be recovered.
    private static func makeModelContainer() -> (ModelContainer, ModelStoreHealth) {
        let schema = Schema(versionedSchema: SongSchemaV6.self)

        do {
            #if DEBUG
            if PlaybackCoordinator.isTesting {
                let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
                let container = try ModelContainer(for: schema, configurations: [configuration])
                let health: ModelStoreHealth = ProcessInfo.processInfo.arguments.contains("--store-unavailable")
                    ? .inMemory(reason: "UI test fixture") : .onDisk
                return (container, health)
            }
            #endif
            let onDisk = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
            LibraryUpgrade.backUpStore(at: onDisk.url, defaults: .standard)
            let container = try ModelContainer(for: schema,
                                               migrationPlan: SongMigrationPlan.self,
                                               configurations: [onDisk])
            try LibraryUpgrade.finish(in: container, defaults: .standard)
            return (container, .onDisk)
        } catch {
            let failure = error as NSError
            Log.library.error("Could not open the on-disk model store, falling back to memory: \(failure.domain, privacy: .public) \(failure.code, privacy: .public) \(String(describing: error), privacy: .private)")

            do {
                // An in-memory store starts empty, so it needs no migration.
                let inMemory = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
                let container = try ModelContainer(for: schema, configurations: [inMemory])
                return (container, .inMemory(reason: String(describing: error)))
            } catch {
                // The app cannot run without a store.
                fatalError("Could not create an in-memory ModelContainer either: \(error)")
            }
        }
    }

    private var adaptationPolicy: AdaptationPolicy {
        AdaptationPolicy(enabled: adaptationEnabled, backgroundEnabled: backgroundAdaptationEnabled,
                         locked: contextLocked, inBackground: scenePhase == .background,
                         authorization: locationHandler.authorizationStatus,
                         precise: !locationHandler.hasReducedAccuracy, lowEnergy: lowEnergy || lowPower,
                         idle: idle, hasMusic: AudioPlayerManager.shared.hasLibrarySongs,
                         dwell: dwell, transition: transition,
                         forced: DebugMode.forcedContext(enabled: debugMode, key: debugContext))
    }

    var body: some Scene {
        WindowGroup {
            ContentView(idle: $idle)
                .environment(locationHandler)
                .environment(contextDetector)
                .environment(\.modelStoreHealth, storeHealth)
                .environment(\.effectsEnabled, !lowEnergy && !lowPower)
                .environment(\.surface, liquidGlass ? .glass : .solid)
                .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
                    lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
                }
                .onChange(of: adaptationPolicy, initial: true) { _, current in
                    guard !PlaybackCoordinator.isTesting else { return }
                    playbackCoordinator.update(current)
                    if current.enabled && !current.inBackground && current.authorization == .notDetermined {
                        locationHandler.requestLocationAuthorization()
                    }
                }
                .task(priority: .utility) {
                    guard !PlaybackCoordinator.isTesting, !storeHealth.isDegraded else { return }
                    await LibraryBackfill.run(in: sharedModelContainer.mainContext, audio: .shared)
                }
                #if DEBUG
                .task {
                    if SampleLibrary.hasImport {
                        await SampleLibrary.importFiles(into: sharedModelContainer.mainContext, audio: .shared)
                    }
                }
                .task {
                    if PlaybackCoordinator.isTesting, let previewProvider {
                        previewProvider.start()
                        contextDetector.start()
                    }
                }
                #endif
        }
        .modelContainer(sharedModelContainer)
    }
}
