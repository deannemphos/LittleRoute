import AppIntents
import CoreLocation
import Foundation
import SwiftData
import UIKit
import os

// MARK: - Intents

extension MusicContext: AppEnum {
    // Shortcuts reads these while building, so they must be literals that repeat displayName.
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Context"
    static let caseDisplayRepresentations: [MusicContext: DisplayRepresentation] = [
        .all: "All",
        .gym: "Gyms",
        .restaurant: "Restaurants",
        .store: "Stores",
        .park: "Parks",
        .home: "Home",
        .work: "Work",
        .street: "Streets",
        .driving: "Driving",
        .beach: "Beaches",
        .mountain: "Mountains",
        .city: "Cities",
        .town: "Towns",
        .water: "Water",
        .rainy: "Rainy",
        .snowy: "Snowy",
        .traveling: "Traveling",
        .nightlife: "Nightlife"
    ]
}

struct PlayContextIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play context"
    static let description = IntentDescription("Plays a context's songs and holds it.")

    @Parameter(title: "Context")
    var context: MusicContext

    static var parameterSummary: some ParameterSummary {
        Summary("Play \(\.$context)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: ShortcutActions.reply { $0.play(context) }.dialog)
    }
}

struct HoldPlaceIntent: AppIntent {
    static let title: LocalizedStringResource = "Hold this place"
    static let description = IntentDescription("Keeps the current context as you move.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: ShortcutActions.reply { $0.hold() }.dialog)
    }
}

struct FollowLocationIntent: AppIntent {
    static let title: LocalizedStringResource = "Follow my location"
    static let description = IntentDescription("Lets the music change with the place again.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: ShortcutActions.reply { $0.follow() }.dialog)
    }
}

struct LittleRouteShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: PlayContextIntent(),
                    phrases: ["Play \(\.$context) in \(.applicationName)",
                              "Play \(\.$context) with \(.applicationName)",
                              "Play music for a place in \(.applicationName)"],
                    shortTitle: "Play context", systemImageName: "play.fill")
        AppShortcut(intent: HoldPlaceIntent(),
                    phrases: ["Hold this place in \(.applicationName)",
                              "Stay with this place in \(.applicationName)"],
                    shortTitle: "Hold this place", systemImageName: "lock.fill")
        AppShortcut(intent: FollowLocationIntent(),
                    phrases: ["Follow my location in \(.applicationName)",
                              "Follow me with \(.applicationName)"],
                    shortTitle: "Follow my location", systemImageName: "location.fill")
    }
}

// MARK: - Replies

enum ShortcutReply: Equatable {
    case playing(MusicContext)
    case holding(MusicContext)
    case following
    case noSongs(MusicContext)
    case cannotPlay(MusicContext)
    case importing
    case emptyLibrary
    case libraryUnavailable
    case unknownPlace
    case needsLocation
    case needsPreciseLocation
    case needsOpening

    var text: String {
        switch self {
        case .playing(let context): return "Playing \(context.displayName)"
        case .holding(let context): return "Holding \(context.displayName)"
        case .following: return "Following your location"
        case .noSongs(let context): return "No songs for \(context.displayName)"
        case .cannotPlay(let context): return "Couldn't play \(context.displayName)"
        case .importing: return "Songs are still being added. Try again soon."
        case .emptyLibrary: return "Add music in LittleRoute first"
        case .libraryUnavailable: return "Your library can't be opened. Nothing was deleted."
        case .unknownPlace: return "LittleRoute doesn't know this place yet"
        case .needsLocation: return "Turn on location in LittleRoute first"
        case .needsPreciseLocation: return "LittleRoute needs Precise Location to follow you"
        case .needsOpening: return "Open LittleRoute to follow your location"
        }
    }

    var dialog: IntentDialog { IntentDialog(stringLiteral: text) }
}

// MARK: - Actions

/// An intent can launch the app without a scene, so nothing here relies on a view having loaded the queue.
@MainActor
final class ShortcutActions {
    static var shared: ShortcutActions?

    private let coordinator: PlaybackCoordinator
    private let audio: AudioPlayerManager
    private let modelContext: ModelContext
    private let storeHealth: ModelStoreHealth
    private let defaults: UserDefaults
    private let isTracking: () -> Bool
    private let policy: () -> AdaptationPolicy

    init(coordinator: PlaybackCoordinator, audio: AudioPlayerManager, modelContext: ModelContext,
         storeHealth: ModelStoreHealth, defaults: UserDefaults = .standard,
         isTracking: @escaping () -> Bool, policy: @escaping () -> AdaptationPolicy) {
        self.coordinator = coordinator
        self.audio = audio
        self.modelContext = modelContext
        self.storeHealth = storeHealth
        self.defaults = defaults
        self.isTracking = isTracking
        self.policy = policy
    }

    convenience init(coordinator: PlaybackCoordinator, audio: AudioPlayerManager, location: LocationHandler,
                     modelContext: ModelContext, storeHealth: ModelStoreHealth) {
        self.init(coordinator: coordinator, audio: audio, modelContext: modelContext, storeHealth: storeHealth,
                  isTracking: { location.currentLocation != nil },
                  policy: {
            var policy = AdaptationPolicy(savedIn: .standard)
            policy.inBackground = UIApplication.shared.applicationState == .background
            policy.authorization = location.authorizationStatus
            policy.precise = !location.hasReducedAccuracy
            policy.lowEnergy = policy.lowEnergy || ProcessInfo.processInfo.isLowPowerModeEnabled
            policy.hasMusic = audio.hasLibrarySongs
            return policy
        })
    }

    static func reply(_ action: (ShortcutActions) -> ShortcutReply) -> ShortcutReply {
        shared.map(action) ?? .libraryUnavailable
    }

    func play(_ context: MusicContext) -> ShortcutReply {
        guard !storeHealth.isDegraded else { return .libraryUnavailable }
        guard !audio.isImporting else { return .importing }
        coordinator.update(policy())
        let songs: [Song]
        do {
            songs = try modelContext.fetch(FetchDescriptor<Song>())
        } catch {
            Log.library.error("A shortcut could not read the library")
            return .libraryUnavailable
        }
        guard ContextHold.play(context, from: audio.playlists.active?.id, songs: songs,
                               audio: audio, in: defaults) else { return .noSongs(context) }
        coordinator.update(policy())
        return audio.isPaused ? .cannotPlay(context) : .playing(context)
    }

    func hold() -> ShortcutReply {
        guard !storeHealth.isDegraded else { return .libraryUnavailable }
        coordinator.update(policy())
        let current = policy()
        let context = audio.currentContext
        // All is where the app starts, before it has found any place.
        guard current.locked || context != .all else { return current.missingLocation ?? .unknownPlace }
        ContextHold.remember(context, in: defaults)
        ContextHold.hold(in: defaults)
        coordinator.update(policy())
        return .holding(context)
    }

    func follow() -> ShortcutReply {
        guard !storeHealth.isDegraded else { return .libraryUnavailable }
        coordinator.update(policy())
        let tracking = isTracking()
        ContextHold.release(in: defaults)
        let current = policy()
        coordinator.update(current)
        if let missing = current.missingLocation { return missing }
        guard current.hasMusic else { return .emptyLibrary }
        return current.mode(playing: true, tracking: tracking) == .off ? .needsOpening : .following
    }
}

extension AdaptationPolicy {
    /// The saved settings, under the keys LittleRouteApp observes.
    init(savedIn defaults: UserDefaults) {
        self.init()
        enabled = defaults.bool(forKey: SettingsKey.adaptationEnabled)
        backgroundEnabled = defaults.bool(forKey: SettingsKey.backgroundAdaptationEnabled)
        locked = defaults.bool(forKey: ContextHold.key)
        lowEnergy = defaults.bool(forKey: SettingsKey.lowEnergy)
        dwell = defaults.object(forKey: SettingsKey.zoneDwell) as? Double ?? dwell
        transition = defaults.string(forKey: SettingsKey.musicTransition).flatMap(MusicTransition.init(rawValue:)) ?? transition
        forced = DebugMode.forcedContext(enabled: defaults.bool(forKey: DebugMode.enabledKey),
                                         key: defaults.string(forKey: DebugMode.contextKey) ?? "")
    }

    var missingLocation: ShortcutReply? {
        guard enabled, authorization == .authorizedWhenInUse || authorization == .authorizedAlways else {
            return .needsLocation
        }
        return precise ? nil : .needsPreciseLocation
    }
}
