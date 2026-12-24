import Testing
import Foundation
import SwiftData
import CoreLocation
import MapKit
@testable import LittleRoute

@MainActor
struct PlaybackCoordinatorTests {
    private final class Store: KeyValueStoring {
        var values: [String: Any] = [:]
        func data(forKey key: String) -> Data? { values[key] as? Data }
        func double(forKey key: String) -> Double { values[key] as? Double ?? 0 }
        func set(_ value: Any?, forKey key: String) { values[key] = value }
        func removeObject(forKey key: String) { values.removeValue(forKey: key) }
    }

    private final class Provider: POIProviding {
        var currentLocation: CLLocation?
        var onLocationUpdate: ((CLLocation) -> Void)?
        var cancellations = 0
        func cancelSearch() { cancellations += 1 }
        func getPointsOfInterest(radius: CLLocationDistance, filter: [MKPointOfInterestCategory]?,
                                 completion: @escaping @MainActor (Result<[MKMapItem], Error>) -> Void) {
            completion(.success([]))
        }
    }

    @Test func confirmedContextReachesPlaybackWithoutAnyView() throws {
        let schema = Schema(versionedSchema: SongSchemaV5.self)
        let container = try ModelContainer(for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let audio = AudioPlayerManager(managesSystemAudio: false)
        let provider = Provider()
        let detector = ContextDetector(poiProvider: provider, minimumResidenceDuration: 0, store: Store(), weatherProvider: nil)
        let coordinator = PlaybackCoordinator(detector: detector, audio: audio,
                                              modelContext: container.mainContext, storeHealth: .onDisk)
        coordinator.update(AdaptationPolicy(enabled: true, authorization: .authorizedWhenInUse, precise: true))
        let editContext = ModelContext(container)
        editContext.insert(Song(title: "Newly Imported", songName: "fresh-song", artist: "Test",
                                locations: ["park"], populationMin: 0, populationMax: 1))
        try editContext.save()
        var clock = Date()
        detector.now = { clock }
        for _ in 0..<7 {
            detector.process(observation: .park)
            clock.addTimeInterval(5)
        }
        #expect(detector.confirmedContext == .park)
        #expect(audio.currentContext == .park)
        #expect(audio.isPaused)
        #expect(audio.songQueue.map(\.title) == ["Newly Imported"])
        detector.stop()
    }

    @Test func aHeldContextReturnsAfterRelaunch() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let schema = Schema(versionedSchema: SongSchemaV5.self)
        let container = try ModelContainer(for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        container.mainContext.insert(Song(title: "Sand", songName: "sand", artist: "Test",
                                          locations: ["beach"], populationMin: 0, populationMax: 1))
        try container.mainContext.save()
        ContextHold.remember(.beach, in: defaults)
        for locked in [true, false] {
            let provider = Provider()
            let audio = AudioPlayerManager(managesSystemAudio: false)
            let detector = ContextDetector(poiProvider: provider, initialContext: .park, store: Store(), weatherProvider: nil)
            let coordinator = PlaybackCoordinator(detector: detector, audio: audio, modelContext: container.mainContext,
                                                  storeHealth: .onDisk, defaults: defaults)
            coordinator.update(AdaptationPolicy(enabled: true, locked: locked))
            #expect(audio.currentContext == (locked ? .beach : .park))
        }
    }

    @Test func degradedStoreDoesNotSeedOrStartPlayback() throws {
        let schema = Schema(versionedSchema: SongSchemaV5.self)
        let container = try ModelContainer(for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let provider = Provider()
        let detector = ContextDetector(poiProvider: provider, store: Store(), weatherProvider: nil)
        let audio = AudioPlayerManager(managesSystemAudio: false)
        let coordinator = PlaybackCoordinator(detector: detector, audio: audio,
                                              modelContext: container.mainContext, storeHealth: .inMemory(reason: "fixture"))
        coordinator.update(AdaptationPolicy(enabled: true, authorization: .authorizedAlways, precise: true))
        #expect(provider.onLocationUpdate == nil)
        #expect(try container.mainContext.fetchCount(FetchDescriptor<Song>()) == 0)
        #expect(audio.songQueue.isEmpty)
        #expect(audio.isPaused)
        detector.stop()
    }

    @Test func backgroundRequiresExplicitOptInAndPlayback() {
        var policy = AdaptationPolicy(enabled: true, authorization: .authorizedWhenInUse, precise: true)
        #expect(policy.mode(playing: false) == .foreground)
        policy.hasMusic = false
        #expect(policy.mode(playing: true) == .off)
        policy.hasMusic = true
        policy.idle = true
        #expect(policy.mode(playing: false) == .off)
        #expect(policy.mode(playing: true) == .foreground)
        policy.idle = false
        policy.inBackground = true
        #expect(policy.mode(playing: true) == .off)
        policy.backgroundEnabled = true
        #expect(policy.mode(playing: true) == .off)
        policy.authorization = .authorizedAlways
        #expect(policy.mode(playing: true) == .backgroundCapable)
        #expect(policy.mode(playing: false) == .off)
        policy.backgroundEnabled = false
        #expect(policy.mode(playing: true) == .off)
        policy.inBackground = false
        policy.precise = false
        #expect(policy.mode(playing: true) == .off)
        policy.precise = true
        policy.authorization = .denied
        #expect(policy.mode(playing: true) == .off)
    }

    @Test func whenInUseOnlyContinuesTrackingThatIsAlreadyRunning() {
        var policy = AdaptationPolicy(enabled: true, backgroundEnabled: true, authorization: .authorizedWhenInUse,
                                      precise: true)
        #expect(policy.mode(playing: true) == .backgroundCapable)
        #expect(policy.mode(playing: false) == .foreground)
        #expect(policy.mode(playing: false, tracking: true, recentlyPlaying: true) == .backgroundCapable)
        policy.inBackground = true
        #expect(policy.mode(playing: true) == .off)
        #expect(policy.mode(playing: true, tracking: true) == .backgroundCapable)
        #expect(policy.mode(playing: false, tracking: true, recentlyPlaying: true) == .backgroundCapable)
        #expect(policy.mode(playing: false, tracking: true) == .off)
        #expect(policy.mode(playing: false, tracking: false, recentlyPlaying: true) == .off)
        policy.authorization = .authorizedAlways
        #expect(policy.mode(playing: false, tracking: true, recentlyPlaying: true) == .off)
        policy.authorization = .authorizedWhenInUse
        policy.backgroundEnabled = false
        #expect(policy.mode(playing: true, tracking: true) == .off)
    }

    @Test func briefBackgroundPauseKeepsTrackingAndALongOneNeedsTheForeground() async throws {
        let schema = Schema(versionedSchema: SongSchemaV5.self)
        let container = try ModelContainer(for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let audio = AudioPlayerManager(managesSystemAudio: false)
        let provider = Provider()
        let detector = ContextDetector(poiProvider: provider, store: Store(), weatherProvider: nil)
        let coordinator = PlaybackCoordinator(detector: detector, audio: audio, modelContext: container.mainContext,
                                              storeHealth: .onDisk, pauseGrace: .milliseconds(300))
        var policy = AdaptationPolicy(enabled: true, backgroundEnabled: true, authorization: .authorizedWhenInUse,
                                      precise: true)
        coordinator.update(policy)
        audio.isPaused = false
        coordinator.update(policy)
        policy.inBackground = true
        coordinator.update(policy)
        #expect(provider.onLocationUpdate != nil)
        audio.isPaused = true
        coordinator.update(policy)
        #expect(provider.onLocationUpdate != nil)
        for _ in 0..<100 where provider.onLocationUpdate != nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(provider.onLocationUpdate == nil)
        audio.isPaused = false
        coordinator.update(policy)
        #expect(provider.onLocationUpdate == nil)
        policy.inBackground = false
        coordinator.update(policy)
        #expect(provider.onLocationUpdate != nil)
        audio.isPaused = true
        policy.enabled = false
        coordinator.update(policy)
    }

    @Test func drivingBorrowsTravelingSongsUntilItHasItsOwn() throws {
        let schema = Schema(versionedSchema: SongSchemaV5.self)
        let container = try ModelContainer(for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        func add(_ name: String, _ context: MusicContext) throws {
            container.mainContext.insert(Song(title: name, songName: name, artist: "Test",
                                              locations: [context.storageKey], populationMin: 0, populationMax: 1))
            try container.mainContext.save()
        }
        try add("anywhere", .all)
        let audio = AudioPlayerManager(managesSystemAudio: false)
        let detector = ContextDetector(poiProvider: Provider(), initialContext: .driving, store: Store(), weatherProvider: nil)
        let coordinator = PlaybackCoordinator(detector: detector, audio: audio,
                                              modelContext: container.mainContext, storeHealth: .onDisk)
        var policy = AdaptationPolicy(enabled: true, authorization: .authorizedWhenInUse, precise: true)
        func reapply() {
            policy.locked = true
            coordinator.update(policy)
            policy.locked = false
            coordinator.update(policy)
        }
        coordinator.update(policy)
        #expect(audio.currentContext == .driving)
        try add("road-trip", .traveling)
        reapply()
        #expect(audio.currentContext == .traveling)
        #expect(audio.songQueue.map(\.songName) == ["road-trip", "anywhere"])
        try add("motorway", .driving)
        reapply()
        #expect(audio.currentContext == .driving)
        #expect(audio.songQueue.map(\.songName) == ["motorway", "anywhere"])
        detector.stop()
    }

    @Test func unlockRestoresConfirmedQueueWithoutAnotherTransition() throws {
        let schema = Schema(versionedSchema: SongSchemaV5.self)
        let container = try ModelContainer(for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let audio = AudioPlayerManager(managesSystemAudio: false)
        let provider = Provider()
        let detector = ContextDetector(poiProvider: provider, initialContext: .park, store: Store(), weatherProvider: nil)
        let coordinator = PlaybackCoordinator(detector: detector, audio: audio,
                                              modelContext: container.mainContext, storeHealth: .onDisk)
        var policy = AdaptationPolicy(authorization: .authorizedWhenInUse, precise: true)
        coordinator.update(policy)
        #expect(audio.isPaused)
        #expect(provider.onLocationUpdate == nil)
        policy.enabled = true
        coordinator.update(policy)
        #expect(provider.onLocationUpdate != nil)
        policy.locked = true
        coordinator.update(policy)
        #expect(provider.onLocationUpdate == nil)
        #expect(provider.cancellations == 1)
        let writer = ModelContext(container)
        writer.insert(Song(title: "Added", songName: "new-park", artist: "Test",
                           locations: ["park"], populationMin: 0, populationMax: 1))
        try writer.save()
        policy.locked = false
        coordinator.update(policy)
        #expect(detector.confirmedContext == .park)
        #expect(audio.songQueue.contains { $0.songName == "new-park" })
        #expect(audio.isPaused)
        policy.enabled = false
        coordinator.update(policy)
        #expect(provider.onLocationUpdate == nil)
        #expect(audio.songQueue.contains { $0.songName == "new-park" })
    }

    @Test func aHeldContextGivesWayToTheDetectedOneWhenReleased() throws {
        let schema = Schema(versionedSchema: SongSchemaV5.self)
        let container = try ModelContainer(for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        for context in ["beach", "park"] {
            container.mainContext.insert(Song(title: context, songName: context, artist: "Test",
                                              locations: [context], populationMin: 0, populationMax: 1))
        }
        try container.mainContext.save()
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let audio = AudioPlayerManager(managesSystemAudio: false)
        let detector = ContextDetector(poiProvider: Provider(), initialContext: .park, store: Store(), weatherProvider: nil)
        let coordinator = PlaybackCoordinator(detector: detector, audio: audio,
                                              modelContext: container.mainContext, storeHealth: .onDisk)
        var policy = AdaptationPolicy(enabled: true, authorization: .authorizedWhenInUse, precise: true)
        coordinator.update(policy)
        #expect(audio.currentContext == .park)

        let library = try container.mainContext.fetch(FetchDescriptor<Song>())
        ContextHold.play(.beach, from: nil, songs: library, audio: audio, in: defaults)
        policy.locked = defaults.bool(forKey: ContextHold.key)
        coordinator.update(policy)
        #expect(policy.locked)
        #expect(audio.currentContext == .beach)

        ContextHold.release(in: defaults)
        policy.locked = defaults.bool(forKey: ContextHold.key)
        coordinator.update(policy)
        #expect(!policy.locked)
        #expect(audio.currentContext == .park)
        #expect(audio.songQueue.map(\.title) == ["park"])
        detector.stop()
    }

    @Test func debugContextOverridesDetectionUntilCleared() throws {
        let schema = Schema(versionedSchema: SongSchemaV5.self)
        let container = try ModelContainer(for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        container.mainContext.insert(Song(title: "Sand", songName: "sand", artist: "Test",
                                          locations: ["beach"], populationMin: 0, populationMax: 1))
        container.mainContext.insert(Song(title: "Grass", songName: "grass", artist: "Test",
                                          locations: ["park"], populationMin: 0, populationMax: 1))
        try container.mainContext.save()
        let audio = AudioPlayerManager(managesSystemAudio: false)
        let provider = Provider()
        let detector = ContextDetector(poiProvider: provider, initialContext: .park, store: Store(), weatherProvider: nil)
        let coordinator = PlaybackCoordinator(detector: detector, audio: audio,
                                              modelContext: container.mainContext, storeHealth: .onDisk)
        var policy = AdaptationPolicy(enabled: true, authorization: .authorizedWhenInUse, precise: true)
        policy.forced = .beach
        coordinator.update(policy)
        #expect(audio.currentContext == .beach)
        #expect(provider.onLocationUpdate == nil)
        policy.forced = .park
        coordinator.update(policy)
        #expect(audio.currentContext == .park)
        policy.forced = .beach
        coordinator.update(policy)
        #expect(audio.songQueue.map(\.title) == ["Sand"])
        policy.forced = nil
        coordinator.update(policy)
        #expect(audio.currentContext == .park)
        #expect(provider.onLocationUpdate != nil)
        detector.stop()
    }
}
