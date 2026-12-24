import Testing
import Foundation
import AVFoundation
import AppIntents
import CoreLocation
import MapKit
import SwiftData
@testable import LittleRoute

@MainActor
@Suite(.serialized)
struct ShortcutTests {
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
        func cancelSearch() {}
        func getPointsOfInterest(radius: CLLocationDistance, filter: [MKPointOfInterestCategory]?,
                                 completion: @escaping @MainActor (Result<[MKMapItem], Error>) -> Void) {
            completion(.success([]))
        }
    }

    @MainActor
    private final class Phone {
        let suite: String
        let defaults: UserDefaults
        let container: ModelContainer
        let audio: AudioPlayerManager
        let provider: Provider
        let detector: ContextDetector
        let coordinator: PlaybackCoordinator
        let health: ModelStoreHealth
        var inBackground = true
        var authorization = CLAuthorizationStatus.authorizedAlways
        var precise = true
        var hasMusic = true

        init(place: MusicContext = .all, health: ModelStoreHealth = .onDisk, brokenAudio: Bool = false) throws {
            let suite = UUID().uuidString
            let defaults = try #require(UserDefaults(suiteName: suite))
            defaults.set(true, forKey: "adaptationEnabled")
            defaults.set(true, forKey: "backgroundAdaptationEnabled")
            let schema = Schema(versionedSchema: SongSchemaV6.self)
            let container = try ModelContainer(for: schema,
                configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
            for context in [MusicContext.beach, .park] {
                container.mainContext.insert(Song(title: context.storageKey, songName: context.storageKey,
                                                  artist: "Test", locations: [context.storageKey]))
            }
            try container.mainContext.save()
            let sound = PlaybackAudioFixture.wav()
            let audio = AudioPlayerManager(playerFactory: { _ in
                if brokenAudio { throw CocoaError(.fileReadCorruptFile) }
                return try AVAudioPlayer(data: sound)
            }, managesSystemAudio: false)
            let provider = Provider()
            let detector = ContextDetector(poiProvider: provider, initialContext: place, store: Store(), weatherProvider: nil)
            self.suite = suite
            self.defaults = defaults
            self.container = container
            self.audio = audio
            self.provider = provider
            self.detector = detector
            self.health = health
            coordinator = PlaybackCoordinator(detector: detector, audio: audio, modelContext: container.mainContext,
                                              storeHealth: health, defaults: defaults)
        }

        var held: Bool { defaults.bool(forKey: ContextHold.key) }

        func makeActions() -> ShortcutActions {
            ShortcutActions(coordinator: coordinator, audio: audio, modelContext: container.mainContext,
                            storeHealth: health, defaults: defaults,
                            isTracking: { self.provider.onLocationUpdate != nil }, policy: { self.policy })
        }

        var policy: AdaptationPolicy {
            var policy = AdaptationPolicy(savedIn: defaults)
            policy.inBackground = inBackground
            policy.authorization = authorization
            policy.precise = precise
            policy.hasMusic = hasMusic
            return policy
        }

        func close() {
            audio.reloadQueue(newContext: .all, shuffle: false, songs: [])
            detector.stop()
            defaults.removePersistentDomain(forName: suite)
        }
    }

    @Test func playingWithoutASceneLoadsTheLibraryAndHolds() throws {
        let phone = try Phone()
        defer { phone.close() }
        #expect(phone.makeActions().play(.beach) == .playing(.beach))
        #expect(phone.audio.currentContext == .beach)
        #expect(phone.audio.currentSong?.songName == "beach")
        #expect(!phone.audio.isPaused)
        #expect(phone.held)
        #expect(ContextHold.remembered(in: phone.defaults) == .beach)
        #expect(phone.provider.onLocationUpdate == nil)

        phone.inBackground = false
        phone.coordinator.update(phone.policy)
        #expect(phone.audio.currentContext == .beach)
        #expect(!phone.audio.isPaused)
    }

    @Test func aContextWithoutSongsKeepsTheHeldOne() throws {
        let phone = try Phone()
        defer { phone.close() }
        ContextHold.remember(.park, in: phone.defaults)
        ContextHold.hold(in: phone.defaults)
        #expect(phone.makeActions().play(.gym) == .noSongs(.gym))
        #expect(phone.audio.currentContext == .park)
        #expect(phone.audio.isPaused)
        #expect(ContextHold.remembered(in: phone.defaults) == .park)
    }

    @Test func musicThatCannotStartIsReported() throws {
        let phone = try Phone(brokenAudio: true)
        defer { phone.close() }
        #expect(phone.makeActions().play(.beach) == .cannotPlay(.beach))
    }

    @Test func anUnopenedLibraryChangesNothing() throws {
        let phone = try Phone(health: .inMemory(reason: "fixture"))
        defer { phone.close() }
        let actions = phone.makeActions()
        #expect(actions.play(.beach) == .libraryUnavailable)
        #expect(actions.hold() == .libraryUnavailable)
        #expect(!phone.held)
        ContextHold.hold(in: phone.defaults)
        #expect(actions.follow() == .libraryUnavailable)
        #expect(phone.held)
        #expect(phone.audio.songQueue.isEmpty)
    }

    @Test func holdingKeepsTheCurrentPlace() throws {
        let phone = try Phone(place: .park)
        defer { phone.close() }
        #expect(phone.makeActions().hold() == .holding(.park))
        #expect(phone.held)
        #expect(ContextHold.remembered(in: phone.defaults) == .park)
        #expect(phone.audio.isPaused)
    }

    @Test func holdingAgainKeepsTheHeldContextAfterRelaunch() throws {
        let phone = try Phone()
        defer { phone.close() }
        ContextHold.remember(.beach, in: phone.defaults)
        ContextHold.hold(in: phone.defaults)
        #expect(phone.makeActions().hold() == .holding(.beach))
        #expect(ContextHold.remembered(in: phone.defaults) == .beach)
    }

    @Test func anUnknownPlaceIsNotHeld() throws {
        let phone = try Phone()
        defer { phone.close() }
        let actions = phone.makeActions()
        #expect(actions.hold() == .unknownPlace)
        phone.defaults.set(false, forKey: "adaptationEnabled")
        #expect(actions.hold() == .needsLocation)
        #expect(!phone.held)
    }

    @Test func followingReleasesTheHoldAndTracksWhilePlaying() throws {
        let phone = try Phone(place: .park)
        defer { phone.close() }
        let actions = phone.makeActions()
        #expect(actions.play(.beach) == .playing(.beach))
        #expect(actions.follow() == .following)
        #expect(!phone.held)
        #expect(phone.provider.onLocationUpdate != nil)
        #expect(phone.audio.currentContext == .park)
    }

    @Test func followingSaysWhenLocationIsMissing() throws {
        let phone = try Phone()
        defer { phone.close() }
        let actions = phone.makeActions()
        ContextHold.hold(in: phone.defaults)
        phone.authorization = .denied
        #expect(actions.follow() == .needsLocation)
        #expect(!phone.held)
        phone.authorization = .authorizedAlways
        phone.precise = false
        #expect(actions.follow() == .needsPreciseLocation)
        phone.precise = true
        phone.defaults.set(false, forKey: "adaptationEnabled")
        #expect(actions.follow() == .needsLocation)
        #expect(!phone.defaults.bool(forKey: "adaptationEnabled"))
    }

    @Test func followingFromTheBackgroundCanNeedTheApp() throws {
        let phone = try Phone()
        defer { phone.close() }
        phone.authorization = .authorizedWhenInUse
        let actions = phone.makeActions()
        #expect(actions.follow() == .needsOpening)
        phone.inBackground = false
        #expect(actions.follow() == .following)
        #expect(actions.play(.beach) == .playing(.beach))
        #expect(actions.follow() == .following)
        phone.inBackground = true
        #expect(actions.follow() == .following)
    }

    @Test func followingNeedsMusic() throws {
        let phone = try Phone()
        defer { phone.close() }
        phone.hasMusic = false
        #expect(phone.makeActions().follow() == .emptyLibrary)
    }

    @Test func shortcutNamesMatchTheApp() {
        #expect(MusicContext.caseDisplayRepresentations.count == MusicContext.allCases.count)
        for context in MusicContext.allCases {
            let title = MusicContext.caseDisplayRepresentations[context].map { String(localized: $0.title) }
            #expect(title == context.displayName)
            #expect(context.rawValue == context.storageKey)
        }
    }

    @Test func savedSettingsMatchTheAppsDefaults() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(AdaptationPolicy(savedIn: defaults) == AdaptationPolicy())
        defaults.set(12.0, forKey: "zoneDwell")
        defaults.set(MusicTransition.finish.rawValue, forKey: "musicTransition")
        defaults.set(true, forKey: ContextHold.key)
        #expect(AdaptationPolicy(savedIn: defaults) == AdaptationPolicy(locked: true, dwell: 12, transition: .finish))
    }
}
