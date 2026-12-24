import Foundation
import CoreLocation
import SwiftData
import Observation
import os

enum DebugMode {
    static let enabledKey = "debugMode"
    static let contextKey = "debugContext"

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

    func mode(playing: Bool) -> Mode {
        guard enabled, hasMusic, !locked, forced == nil, precise, playing || !idle,
              authorization == .authorizedWhenInUse || authorization == .authorizedAlways else { return .off }
        if backgroundEnabled, authorization == .authorizedAlways, playing { return .backgroundCapable }
        return inBackground ? .off : .foreground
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

    init(detector: ContextDetector, audio: AudioPlayerManager, location: LocationHandler? = nil,
         modelContext: ModelContext, storeHealth: ModelStoreHealth) {
        self.detector = detector
        self.audio = audio
        self.location = location
        self.modelContext = modelContext
        self.storeHealth = storeHealth
    }

    func update(_ policy: AdaptationPolicy) {
        let previouslyForced = self.policy.forced
        self.policy = policy
        guard !storeHealth.isDegraded else { return }
        detector.setDwell(policy.dwell)
        if !policy.enabled || policy.locked { needsConfirmedQueue = true }
        if started {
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
            audio.reloadQueue(newContext: policy.forced ?? detector.confirmedContext, shuffle: audio.isShuffled, songs: songs)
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
        let mode = policy.mode(playing: !audio.isPaused)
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

    private func apply(_ context: MusicContext) {
        guard !storeHealth.isDegraded else { return }
        do {
            let library = ModelContext(modelContext.container)
            try withExtendedLifetime(library) {
                let songs = try library.fetch(FetchDescriptor<Song>())
                audio.switchContext(to: context, songs: songs,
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
