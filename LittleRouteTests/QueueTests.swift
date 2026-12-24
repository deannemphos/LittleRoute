import AVFoundation
import Foundation
import Testing
import UIKit
@testable import LittleRoute

@MainActor
@Suite(.serialized)
struct QueueTests {
    private final class Players {
        var loaded: [AVAudioPlayer] = []
    }

    private let players = Players()

    private func song(_ name: String, _ contexts: MusicContext...) -> Song {
        Song(title: name, songName: name, artist: nil, locations: contexts.map(\.storageKey), isImported: true)
    }

    private func manager(_ library: [Song], context: MusicContext = .all, shuffle: Bool = false,
                         artworkLoader: AudioPlayerManager.ArtworkLoader? = nil) -> AudioPlayerManager {
        let audio = PlaybackAudioFixture.wav()
        let manager = AudioPlayerManager(playerFactory: { [players] _ in
            let player = try AVAudioPlayer(data: audio)
            players.loaded.append(player)
            return player
        }, managesSystemAudio: false, artworkLoader: artworkLoader)
        manager.reloadQueue(newContext: context, shuffle: shuffle, songs: library)
        return manager
    }

    private func stop(_ manager: AudioPlayerManager) {
        manager.reloadQueue(newContext: .all, shuffle: false, songs: [])
    }

    private func names(_ manager: AudioPlayerManager) -> [String] { manager.songQueue.map(\.songName) }

    private func finishSong(_ manager: AudioPlayerManager) async throws {
        let player = try #require(players.loaded.last)
        player.stop()
        manager.audioPlayerDidFinishPlaying(player, successfully: true)
        try await Task.sleep(for: .milliseconds(30))
    }

    // MARK: Finishing the current song

    @Test func pausingWhileFinishingResumesTheSameSongThenPlaysFromTheTop() async throws {
        let library = [song("beach", .beach), song("gym-a", .gym), song("gym-b", .gym)]
        let manager = manager(library, context: .beach)
        defer { stop(manager) }
        manager.musicPlayPause()
        manager.seek(to: 3)
        manager.switchContext(to: .gym, songs: library, finishCurrent: true)
        manager.musicPlayPause()
        manager.musicPlayPause()
        #expect(manager.currentSong?.songName == "beach")
        #expect(manager.currentTime > 2.5)
        #expect(!manager.isPaused)
        #expect(players.loaded.count == 1)
        try await finishSong(manager)
        #expect(manager.currentSong?.songName == "gym-a")
    }

    @Test func anInterruptionWhileFinishingResumesTheSameSong() {
        let library = [song("beach", .beach), song("gym", .gym)]
        let manager = manager(library, context: .beach)
        defer { stop(manager) }
        manager.musicPlayPause()
        manager.switchContext(to: .gym, songs: library, finishCurrent: true)
        manager.interruptionBegan()
        #expect(manager.isPaused)
        manager.interruptionEnded(shouldResume: true)
        #expect(manager.currentSong?.songName == "beach")
        #expect(!manager.isPaused)
        manager.interruptionBegan()
        manager.interruptionEnded(shouldResume: false)
        #expect(manager.isPaused)
        manager.interruptionEnded(shouldResume: true)
        #expect(manager.isPaused)
    }

    // MARK: Play next

    @Test func playNextSurvivesRebuildsUntilPlayed() {
        let library = [song("a", .all), song("b", .all), song("c", .all), song("d", .all), song("outside", .gym)]
        let manager = manager(library)
        defer { stop(manager) }
        manager.playNext(library[4])
        manager.playNext(library[3])
        #expect(names(manager) == ["a", "d", "outside", "b", "c"])
        manager.reloadQueue(newContext: .all, shuffle: false, songs: library)
        #expect(names(manager) == ["a", "d", "outside", "b", "c"])
        manager.toggleShuffle()
        #expect(names(manager).prefix(3) == ["a", "d", "outside"])
        manager.toggleShuffle()
        #expect(names(manager) == ["a", "d", "outside", "b", "c"])

        manager.skip()
        #expect(manager.currentSong?.songName == "d")
        manager.reloadQueue(newContext: .all, shuffle: false, songs: library)
        #expect(names(manager) == ["a", "d", "outside", "b", "c"])
        manager.skip()
        #expect(manager.currentSong?.songName == "outside")
        manager.reloadQueue(newContext: .all, shuffle: false, songs: library)
        #expect(manager.currentSong?.songName == "outside")
        #expect(!manager.isPaused)
        manager.skip()
        #expect(manager.currentSong?.songName == "b")
        manager.reloadQueue(newContext: .all, shuffle: false, songs: library)
        #expect(names(manager) == ["a", "b", "c", "d"])
    }

    @Test func severalPicksPlayOnceEachBeforeTheQueueContinues() {
        let library = [song("a", .all), song("b", .all), song("x", .gym), song("y", .gym), song("z", .gym)]
        let manager = manager(library)
        defer { stop(manager) }
        for pick in library.suffix(3).reversed() { manager.playNext(pick) }
        for name in ["x", "y", "z", "b"] {
            manager.skip()
            #expect(manager.currentSong?.songName == name)
        }
    }

    @Test func deletedSongsLeaveUpNext() {
        let library = [song("a", .all), song("b", .all), song("outside", .gym)]
        let manager = manager(library)
        defer { stop(manager) }
        manager.playNext(library[2])
        manager.playNext(library[1])
        manager.reloadQueue(newContext: .all, shuffle: false, songs: Array(library.prefix(2)))
        #expect(names(manager) == ["a", "b"])
        manager.reloadQueue(newContext: .all, shuffle: false, songs: library)
        #expect(names(manager) == ["a", "b"])
    }

    @Test func playNextSurvivesPlaylistEditsAndContextChanges() {
        let library = [song("a", .all), song("b", .all), song("gym", .gym), song("outside", .park)]
        let manager = manager(library)
        defer { stop(manager) }
        manager.playNext(library[3])
        manager.editPlaylists(songs: library) {
            let id = $0.create(named: "Trip")
            $0.add([library[0].listeningID, library[2].listeningID], to: id)
            $0.activate(id)
        }
        #expect(names(manager) == ["a", "outside"])
        manager.switchContext(to: .gym, songs: library)
        #expect(names(manager) == ["outside", "gym", "a"])
        #expect(manager.currentSong?.songName == "outside")
        manager.skip()
        #expect(manager.currentSong?.songName == "gym")
    }

    @Test func choosingAnotherSongKeepsUpNextAheadOfTheQueue() {
        let library = [song("a", .all), song("b", .all), song("c", .all), song("d", .all)]
        let manager = manager(library)
        defer { stop(manager) }
        manager.playNext(library[3])
        manager.play(song: library[1])
        #expect(names(manager) == ["a", "b", "d", "c"])
        manager.skip()
        #expect(manager.currentSong?.songName == "d")
        manager.skip()
        #expect(manager.currentSong?.songName == "c")
    }

    // MARK: Editing

    @Test func editingTheQueueNeverInterruptsTheCurrentSong() {
        let library = ["a", "b", "c", "d"].map { song($0, .all) }
        let manager = manager(library)
        defer { stop(manager) }
        manager.musicPlayPause()
        manager.seek(to: 3)
        manager.moveInQueue(library[3], after: nil)
        manager.removeFromQueue([library[1]])
        #expect(names(manager) == ["a", "d", "c"])
        manager.clearUpcomingSongs()
        manager.reloadQueue(newContext: .all, shuffle: false, songs: library)
        #expect(names(manager) == ["a"])
        #expect(!manager.isPaused)
        #expect(manager.currentTime > 2.5)
        #expect(players.loaded.count == 1)
    }

    @Test func clearingDuringAFadeKeepsTheCurrentSong() async throws {
        let library = [song("beach", .beach), song("gym", .gym)]
        let manager = manager(library, context: .beach)
        defer { stop(manager) }
        manager.musicPlayPause()
        manager.switchContext(to: .gym, songs: library, fadeDuration: 0.05)
        manager.clearUpcomingSongs()
        try await Task.sleep(for: .milliseconds(200))
        #expect(manager.currentSong?.songName == "beach")
        #expect(!manager.isPaused)
        #expect(players.loaded.count == 1)
        #expect(players.loaded.last?.volume == 1)
    }

    @Test func choosingAPlaylistOrALibrarySongStartsOver() {
        let library = ["a", "b", "c"].map { song($0, .all) }
        let manager = manager(library)
        defer { stop(manager) }
        manager.removeFromQueue([library[1]])
        manager.playFromLibrary(library[1], songs: library)
        #expect(manager.currentSong?.songName == "b")
        #expect(names(manager) == ["a", "b", "c"])
        manager.clearUpcomingSongs()
        manager.activate(playlist: nil, songs: library)
        #expect(names(manager) == ["a", "b", "c"])
    }

    // MARK: Few matches

    @Test func fourMatchesAreFollowedByAllButFiveAreNot() {
        let matches = (1...5).map { song("beach-\($0)", .beach) }
        let library = [song("all", .all), song("gym", .gym)] + matches
        let manager = manager(library, context: .beach)
        defer { stop(manager) }
        #expect(names(manager) == matches.map(\.songName))
        manager.reloadQueue(newContext: .beach, shuffle: false, songs: Array(library.dropLast()))
        #expect(names(manager) == matches.dropLast().map(\.songName) + ["all"])
        #expect(manager.queueSource == .beach)
    }

    @Test func shuffleKeepsMatchesFirst() {
        let matches = Set(["m1", "m2", "m3"])
        let library = (1...8).map { song("all-\($0)", .all) } + matches.sorted().map { song($0, .beach) }
        let manager = manager(library, context: .beach, shuffle: true)
        defer { stop(manager) }
        #expect(Set(names(manager).prefix(3)) == matches)
        manager.reloadQueue(newContext: .beach, shuffle: true, songs: library)
        #expect(Set(names(manager).prefix(3)) == matches)
        #expect(names(manager).count == 11)
    }

    @Test func aNewContextLeavesASongThatOnlyFillsItsQueue() async throws {
        let library = [song("all", .all), song("beach", .beach)]
        let manager = manager(library)
        defer { stop(manager) }
        manager.musicPlayPause()
        manager.switchContext(to: .beach, songs: library, finishCurrent: true)
        #expect(manager.currentSong?.songName == "all")
        #expect(names(manager) == ["beach", "all"])
        try await finishSong(manager)
        #expect(manager.currentSong?.songName == "beach")
        try await finishSong(manager)
        #expect(manager.currentSong?.songName == "all")
        manager.reloadQueue(newContext: .beach, shuffle: false, songs: library)
        #expect(manager.currentSong?.songName == "all")
        #expect(!manager.isPaused)
    }

    // MARK: Media services and artwork

    @Test func aMediaServicesResetReloadsTheSongPausedWhereItWas() {
        let library = [song("a", .all), song("b", .all), song("c", .all)]
        let manager = manager(library)
        defer { stop(manager) }
        manager.skip()
        manager.seek(to: 3)
        manager.recoverFromMediaServicesReset()
        #expect(manager.currentSong?.songName == "b")
        #expect(manager.currentTime >= 3 && manager.currentTime < 4)
        #expect(manager.isPaused)
        #expect(players.loaded.count == 3)
        manager.musicPlayPause()
        #expect(!manager.isPaused)
        manager.skip()
        #expect(manager.currentSong?.songName == "c")
    }

    private func image(side: Int) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in }
    }

    @Test func lateArtworkNeverReplacesTheCurrentSongs() async throws {
        let library = [song("slow", .all), song("fast", .all)]
        let (small, large) = (image(side: 10), image(side: 20))
        let manager = manager(library, artworkLoader: { name, _ in
            guard name == "slow" else { return large }
            _ = await Task.detached { try? await Task.sleep(for: .milliseconds(100)) }.value
            return small
        })
        defer { stop(manager) }
        manager.skip()
        #expect(manager.artwork == nil)
        for _ in 0..<100 where manager.artwork == nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(manager.artwork?.bounds.width == 20)
        try await Task.sleep(for: .milliseconds(200))
        #expect(manager.artwork?.bounds.width == 20)
        stop(manager)
        #expect(manager.artwork == nil)
    }

    @Test func artworkAnswersOffTheMainActor() async throws {
        let loaded = await CoverArt.nowPlaying(songName: "song", url: nil)
        let placeholder = try #require(loaded)
        let size = await Task.detached {
            CoverArt.mediaArtwork(placeholder).image(at: CGSize(width: 100, height: 100))?.size
        }.value
        #expect(size == placeholder.size)
    }
}
