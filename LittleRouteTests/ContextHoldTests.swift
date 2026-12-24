import Testing
import Foundation
import AVFoundation
@testable import LittleRoute

@MainActor
@Suite(.serialized)
struct ContextHoldTests {
    private let library = [
        ContextHoldTests.song("everywhere", .all), ContextHoldTests.song("sand", .beach),
        ContextHoldTests.song("waves", .beach), ContextHoldTests.song("grass", .park)
    ]

    private static func song(_ name: String, _ context: MusicContext) -> Song {
        Song(title: name, songName: name, artist: "Test", locations: [context.storageKey],
             populationMin: 0, populationMax: 1)
    }

    private func withPlayer(_ use: @MainActor (AudioPlayerManager, UserDefaults) async throws -> Void) async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let sound = PlaybackAudioFixture.wav()
        let audio = AudioPlayerManager(playerFactory: { _ in try AVAudioPlayer(data: sound) }, managesSystemAudio: false)
        audio.reloadQueue(newContext: .park, shuffle: false, songs: library)
        defer { audio.reloadQueue(newContext: .all, shuffle: false, songs: []) }
        try await use(audio, defaults)
    }

    @Test func playingAContextStartsItsSongsAndHoldsIt() async throws {
        try await withPlayer { audio, defaults in
            ContextHold.play(.beach, from: nil, songs: library, audio: audio, in: defaults)
            #expect(audio.currentContext == .beach)
            #expect(audio.songQueue.map(\.songName) == ["sand", "waves", "everywhere"])
            #expect(!audio.isPaused)
            #expect(defaults.bool(forKey: ContextHold.key))
            #expect(ContextHold.remembered(in: defaults) == .beach)
            ContextHold.release(in: defaults)
            #expect(!defaults.bool(forKey: ContextHold.key))
        }
    }

    @Test func aPlayingSongGivesWayAndMusicKeepsPlaying() async throws {
        try await withPlayer { audio, defaults in
            audio.musicPlayPause()
            ContextHold.play(.beach, from: nil, songs: library, audio: audio, in: defaults)
            for _ in 0..<100 where audio.currentSong?.songName != "sand" {
                try await Task.sleep(for: .milliseconds(5))
            }
            #expect(audio.currentSong?.songName == "sand")
            #expect(!audio.isPaused)
        }
    }

    @Test func anEmptyContextLeavesTheMusicAlone() async throws {
        try await withPlayer { audio, defaults in
            audio.musicPlayPause()
            ContextHold.play(.gym, from: nil, songs: library, audio: audio, in: defaults)
            #expect(audio.currentContext == .park)
            #expect(audio.currentSong?.songName == "grass")
            #expect(!audio.isPaused)
            #expect(!defaults.bool(forKey: ContextHold.key))
        }
    }

    @Test func theActivePlaylistNarrowsTheContextUnlessItHasNoMatch() async throws {
        try await withPlayer { audio, defaults in
            let id = audio.playlists.create(named: "Trip")
            audio.playlists.add([library[2].listeningID], to: id)
            audio.playlists.activate(id)
            ContextHold.play(.beach, from: id, songs: library, audio: audio, in: defaults)
            #expect(audio.songQueue.map(\.songName) == ["waves"])
            #expect(audio.playlists.active?.id == id)
            ContextHold.play(.park, from: id, songs: library, audio: audio, in: defaults)
            #expect(audio.songQueue.map(\.songName) == ["grass", "everywhere"])
            #expect(audio.playlists.active == nil)
        }
    }

    @Test func aContextReplacesTheLibraryQueueEvenWhenItIsCurrent() async throws {
        try await withPlayer { audio, defaults in
            audio.playFromLibrary(library[3], songs: library)
            #expect(audio.songQueue.count == 4)
            ContextHold.play(.park, from: nil, songs: library, audio: audio, in: defaults)
            #expect(audio.songQueue.map(\.songName) == ["grass", "everywhere"])
            #expect(!audio.isPaused)
        }
    }
}
