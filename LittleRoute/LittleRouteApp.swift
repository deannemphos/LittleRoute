//
//  LittleRouteApp.swift
//  LittleRoute
//
//  Created by Dean Nemphos on 12/4/24.
//

import SwiftUI
import SwiftData

// MARK: - Store health
//
// Which of the two stores the app actually ended up on. This is decided once,
// before any view exists, and nothing re-opens the store afterwards — so it's
// a plain value handed down the environment rather than an observable object.
//
// It exists because the in-memory fallback below is *not* a silent equivalent
// of the real thing: on it the library reads as empty and every edit or import
// is thrown away on quit. Something has to be able to tell the user that, or
// they'll re-import their whole library into a store that forgets it.
enum ModelStoreHealth {

    // the on-disk store opened normally. edits survive a quit.
    case onDisk

    // the on-disk store refused to open, so we're running in memory. reason is
    // the underlying error's description — diagnostic text for a bug report or
    // a log, not user-facing copy.
    case inMemory(reason: String)

    var isDegraded: Bool {
        if case .inMemory = self { return true }
        return false
    }
}

private struct ModelStoreHealthKey: EnvironmentKey {
    // a view with nothing injected above it (a preview, say) should assume the
    // normal case rather than warn about a problem that isn't there.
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
    @AppStorage("adaptationEnabled") private var adaptationEnabled = false
    @AppStorage("backgroundAdaptationEnabled") private var backgroundAdaptationEnabled = false
    @AppStorage("contextLocked") private var contextLocked = false
    @AppStorage("lowEnergy") private var lowEnergy = false
    @AppStorage(Surface.glassKey) private var liquidGlass = false
    @AppStorage("zoneDwell") private var dwell = 30.0
    @AppStorage("musicTransition") private var transition = MusicTransition.fade
    @AppStorage(DebugMode.enabledKey) private var debugMode = false
    @AppStorage(DebugMode.contextKey) private var debugContext = ""
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var idle = false

    // MARK: - App-scoped services
    //
    // These live at app scope, not inside ContentView. SwiftUI re-creates View
    // structs whenever it likes, and @ObservedObject doesn't own its object —
    // so a ContentView re-init used to spin up a second CLLocationManager,
    // throw away the detector's accumulated debt / dwell / buffer state, and
    // leak the old poll timer. @State keeps one instance alive for the whole
    // process. ContextDetector only holds the handler weakly, so something up
    // here has to be the strong owner of LocationHandler too.
    @State private var locationHandler: LocationHandler
    @State private var contextDetector: ContextDetector
    @State private var playbackCoordinator: PlaybackCoordinator
    #if DEBUG
    @State private var previewProvider: ContextPreviewProvider?
    #endif

    // MARK: - Persistence
    //
    // Built from the current VersionedSchema rather than a bare model list, so
    // the schema carries a version identifier and the migration plan has a
    // destination to migrate *to*. Item is gone from the schema here; it gets
    // dropped by the V1 → V2 stage rather than by quietly disappearing from
    // the list. See SongSchema.swift.
    //
    // This has to name the *newest* version — it is the shape the app expects
    // to be running against and the destination the plan migrates to. Pointing
    // it at an older one leaves every @Query in the app asking for a model the
    // container was not built for. Bumping it is step 4 of the checklist at the
    // top of SongSchema.swift; V3 added Song.isImported, V4 rewrote
    // Song.locations from context display names to stable context keys, and V5
    // put a unique constraint on Song.songName after deduplicating the rows
    // that would otherwise have refused it.
    //
    // Both of these are decided together in makeModelContainer(), which is why
    // they're assigned in init() rather than each carrying its own initialiser
    // closure.
    let sharedModelContainer: ModelContainer
    let storeHealth: ModelStoreHealth

    init() {
        PaperBars.install()
        let (container, health) = Self.makeModelContainer()
        sharedModelContainer = container
        storeHealth = health

        // The detector needs the handler, so they're built together here and
        // seeded into @State rather than declared with inline defaults.
        //
        // The weather provider is spelled out because it no longer defaults to
        // WeatherKitProvider() — a default argument that opens a network client
        // is a live dependency hiding in a signature. This is the one place a
        // real one gets built; tests pass nil.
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
        let coordinator = PlaybackCoordinator(detector: detector, audio: AudioPlayerManager.shared, location: handler,
                                              modelContext: container.mainContext, storeHealth: health)
        #if DEBUG
        if SampleLibrary.isRequested {
            SampleLibrary.install(in: container.mainContext, audio: AudioPlayerManager.shared)
        }
        #endif
        _locationHandler = State(initialValue: handler)
        _contextDetector = State(initialValue: detector)
        _playbackCoordinator = State(initialValue: coordinator)
    }

    // MARK: - Container construction
    //
    // This used to fatalError, which meant a corrupt store, a full disk or a
    // migration that threw was an unrecoverable launch crash whose only user-
    // side fix was deleting the app — which deletes the library it was trying
    // to protect. Attaching a migration plan (SongMigrationPlan) added a fresh
    // way to throw here, so the crash got *more* likely, not less.
    //
    // Falling back to memory is a genuine trade, not a free win. The app
    // launches, but the library looks empty and nothing written survives the
    // quit. ContentView shows a persistent warning and both import entry points
    // and library editing are disabled through storeHealth.
    //
    // Note what this deliberately does NOT do: it doesn't delete or move the
    // failed store. Those bytes are the user's library, and a store today's
    // migration can't open may still be readable by a later build or by a
    // repair path we haven't written yet. Wiping it to get a clean launch
    // would be the app doing the exact thing we're trying to spare the user
    // from having to do by hand.
    private static func makeModelContainer() -> (ModelContainer, ModelStoreHealth) {
        let schema = Schema(versionedSchema: SongSchemaV5.self)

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
            let container = try ModelContainer(for: schema,
                                               migrationPlan: SongMigrationPlan.self,
                                               configurations: [onDisk])
            return (container, .onDisk)
        } catch {
            print("Could not open the on-disk model store, falling back to memory: \(error)")

            do {
                // no migration plan on this one. An in-memory store is created
                // empty on every launch, so there is never anything to migrate
                // — running the plan here would only re-introduce the failure
                // mode we're recovering from.
                let inMemory = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
                let container = try ModelContainer(for: schema, configurations: [inMemory])
                return (container, .inMemory(reason: String(describing: error)))
            } catch {
                // Deliberately still fatal. An empty in-memory container needs
                // no file, no disk space and no migration — if the schema
                // itself can't be realised then every screen is a @Query over
                // models that don't exist, and there is no degraded mode left
                // to fall back to. Crashing here is honest; limping isn't an
                // option.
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
                // Both types carry the @Observable macro now, which is the
                // Observable conformance the single-argument .environment(_:)
                // wants — so these are no longer .environmentObject. ContentView
                // reads them back with @Environment(Type.self).
                .environment(locationHandler)
                .environment(contextDetector)
                .environment(\.modelStoreHealth, storeHealth)
                .environment(\.effectsEnabled, !lowEnergy && !lowPower)
                .environment(\.surface, liquidGlass ? .glass : .solid)
                .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
                    lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
                }
                .onChange(of: adaptationPolicy, initial: true) { previous, current in
                    guard !PlaybackCoordinator.isTesting else { return }
                    playbackCoordinator.update(current)
                    if current.enabled && !current.inBackground && current.authorization == .notDetermined {
                        locationHandler.requestLocationAuthorization()
                    }
                    if current.enabled && current.backgroundEnabled && current.authorization == .authorizedWhenInUse &&
                        (!previous.backgroundEnabled || previous.authorization == .notDetermined) {
                        locationHandler.requestBackgroundAuthorization()
                    }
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
