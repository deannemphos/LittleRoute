import Foundation
import CoreLocation
import SwiftData
import Observation
import os

enum DebugMode {
    static let enabledKey = "debugMode"
    static let contextKey = "debugContext"

    static var showsDetails: Bool {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: enabledKey)
        #else
        return false
        #endif
    }

    static func forcedContext(enabled: Bool, key: String) -> MusicContext? {
        #if DEBUG
        return enabled ? MusicContext(storageKey: key) : nil
        #else
        return nil
        #endif
    }
}

struct AdaptationPolicy: Equatable {
    enum Mode { case off, foreground, backgroundCapable }

    var enabled = false
    var backgroundEnabled = false
    var locked = false
    var inBackground = false
    var authorization: CLAuthorizationStatus?
    var precise = false
    var lowEnergy = false
    var idle = false
    var hasMusic = true
    var dwell: TimeInterval = 30
    var transition: MusicTransition = .fade
    var forced: MusicContext?

    /// `tracking` is whether location is already running, and `recentlyPlaying` covers a brief pause.
    func mode(playing: Bool, tracking: Bool = false, recentlyPlaying: Bool = false) -> Mode {
        guard enabled, hasMusic, !locked, forced == nil, precise,
              authorization == .authorizedWhenInUse || authorization == .authorizedAlways else { return .off }
        guard inBackground else {
            if backgroundEnabled, playing || recentlyPlaying { return .backgroundCapable }
            return playing || !idle ? .foreground : .off
        }
        guard backgroundEnabled else { return .off }
        if authorization == .authorizedAlways { return playing ? .backgroundCapable : .off }
        // Without Always, stopping here could not be undone until the app is opened.
        return tracking && (playing || recentlyPlaying) ? .backgroundCapable : .off
    }
}

enum MusicTransition: String, CaseIterable {
    case immediate = "Immediate"
    case fade = "Fade"
    case finish = "Finish Current Song"
}

@MainActor
final class PlaybackCoordinator {
    private let detector: ContextDetector
    private let audio: AudioPlayerManager
    private let location: LocationHandler?
    private let modelContext: ModelContext
    private let storeHealth: ModelStoreHealth
    private var policy = AdaptationPolicy()
    private var started = false
    private var adapting = false
    private var needsConfirmedQueue = true
    private let pauseGrace: Duration
    private let defaults: UserDefaults
    private var recentlyPlaying = false
    private var pauseTask: Task<Void, Never>?

    init(detector: ContextDetector, audio: AudioPlayerManager, location: LocationHandler? = nil,
         modelContext: ModelContext, storeHealth: ModelStoreHealth, pauseGrace: Duration = .seconds(60),
         defaults: UserDefaults = .standard) {
        self.detector = detector
        self.audio = audio
        self.location = location
        self.modelContext = modelContext
        self.storeHealth = storeHealth
        self.pauseGrace = pauseGrace
        self.defaults = defaults
    }

    func update(_ policy: AdaptationPolicy) {
        let previouslyForced = self.policy.forced
        let previouslyLocked = self.policy.locked
        self.policy = policy
        guard !storeHealth.isDegraded else { return }
        detector.setDwell(policy.dwell)
        if !policy.enabled || policy.locked { needsConfirmedQueue = true }
        if started {
            if policy.locked, !previouslyLocked { ContextHold.remember(audio.currentContext, in: defaults) }
            reconcile()
            if policy.forced != previouslyForced {
                apply(policy.forced ?? detector.confirmedContext)
                needsConfirmedQueue = policy.forced != nil
            }
            return
        }
        observeChanges()
        started = true
        do {
            var songs = try modelContext.fetch(FetchDescriptor<Song>())
            if songs.isEmpty { songs = audio.loadSongsFromBundle(modelContext: modelContext) }
            let held = policy.locked ? ContextHold.remembered(in: defaults) : nil
            let context = policy.forced ?? held ?? Self.musicContext(for: detector.confirmedContext, in: audio.playable(songs))
            audio.reloadQueue(newContext: context, shuffle: audio.isShuffled, songs: songs)
        } catch {
            audio.reportPlaybackError("Your music library could not be read. Please reopen LittleRoute to retry.")
            Log.library.error("Playback bootstrap could not read the library")
        }
    }

    private func observeChanges() {
        withObservationTracking {
            _ = audio.isPaused
            _ = settled
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeChanges() }
        }
        reconcile()
    }

    private var settled: Bool {
        !detector.pendingRefresh && detector.candidateContext == nil && detector.bufferedContext == nil &&
            detector.geographicContext == detector.confirmedContext && detector.searchError == nil
    }

    private func reconcile() {
        let playing = !audio.isPaused
        trackPause(playing: playing)
        let mode = policy.mode(playing: playing, tracking: adapting, recentlyPlaying: recentlyPlaying)
        let shouldAdapt = mode != .off
        if adapting != shouldAdapt {
            adapting = shouldAdapt
            if adapting {
                detector.onContextChange = { [weak self] context in self?.apply(context) }
                detector.start()
                if started, needsConfirmedQueue { apply(detector.confirmedContext) }
                needsConfirmedQueue = false
            } else {
                detector.onContextChange = nil
                detector.stop()
            }
        }
        location?.configure(mode, settled: settled, lowEnergy: policy.lowEnergy)
    }

    private func trackPause(playing: Bool) {
        if playing {
            pauseTask?.cancel()
            pauseTask = nil
            recentlyPlaying = true
        } else if recentlyPlaying, pauseTask == nil {
            pauseTask = Task { [weak self, grace = pauseGrace] in
                do { try await Task.sleep(for: grace) } catch { return }
                guard let self, !Task.isCancelled else { return }
                self.pauseTask = nil
                self.recentlyPlaying = false
                self.reconcile()
            }
        }
    }

    /// Car trips played Traveling before Driving started by itself, so its songs stand in until some are tagged Driving.
    static func musicContext(for context: MusicContext, in songs: [Song]) -> MusicContext {
        guard context == .driving, !songs.contains(where: { $0.isTagged(.driving) }),
              songs.contains(where: { $0.isTagged(.traveling) }) else { return context }
        return .traveling
    }

    private func apply(_ context: MusicContext) {
        guard !storeHealth.isDegraded else { return }
        do {
            let library = ModelContext(modelContext.container)
            try withExtendedLifetime(library) {
                let songs = try library.fetch(FetchDescriptor<Song>())
                let target = policy.forced ?? Self.musicContext(for: context, in: audio.playable(songs))
                audio.switchContext(to: target, songs: songs,
                                    fadeDuration: policy.transition == .fade ? 1.5 : 0,
                                    finishCurrent: policy.transition == .finish)
            }
        } catch {
            audio.reportPlaybackError("The new context's music could not be loaded. Keeping the current music.")
            Log.library.error("Context transition could not read the library")
        }
    }

    nonisolated static var isTesting: Bool {
        #if DEBUG
        let process = ProcessInfo.processInfo
        return process.arguments.contains("--ui-testing") ||
            process.environment["XCTestConfigurationFilePath"] != nil ||
            process.environment["XCTestSessionIdentifier"] != nil
        #else
        return false
        #endif
    }
}
