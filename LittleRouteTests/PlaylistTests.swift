import AVFoundation
import Foundation
import SwiftData
import Testing
@testable import LittleRoute

@MainActor
@Suite(.serialized)
struct PlaylistTests {
    private let library = [("a", MusicContext.all), ("b", .beach), ("c", .beach), ("d", .gym), ("e", .all)].map {
        Song(title: $0.0, songName: $0.0, artist: nil, locations: [$0.1.storageKey], isImported: true)
    }

    private func manager(store: UserDefaults? = nil) -> AudioPlayerManager {
        let audio = PlaybackAudioFixture.wav()
        return AudioPlayerManager(playerFactory: { _ in try AVAudioPlayer(data: audio) },
                                  managesSystemAudio: false, positionStore: store)
    }

    private func ids(_ names: String...) -> [String] {
        names.compactMap { name in library.first { $0.songName == name }?.listeningID }
    }

    private func names(_ manager: AudioPlayerManager) -> [String] { manager.songQueue.map(\.songName) }

    @Test func contextsChooseOnlyFromTheSelectedPlaylist() {
        let manager = manager()
        manager.reloadQueue(newContext: .beach, shuffle: false, songs: library)
        #expect(names(manager) == ["b", "c", "a", "e"])
        manager.editPlaylists(songs: library) {
            let id = $0.create(named: "Trip")
            $0.add(ids("a", "c", "d"), to: id)
            $0.activate(id)
        }
        #expect(names(manager) == ["c", "a"])
        manager.switchContext(to: .gym, songs: library, fadeDuration: 0)
        #expect(names(manager) == ["d", "a"])
        manager.switchContext(to: .park, songs: library, fadeDuration: 0)
        #expect(names(manager) == ["a"])
        #expect(manager.queueSource == .all)
        manager.editPlaylists(songs: library) { $0.activate(nil) }
        #expect(names(manager) == ["a", "e"])
    }

    @Test func aPlaylistNeverBorrowsFromTheLibraryWhenNothingMatches() {
        let manager = manager()
        manager.reloadQueue(newContext: .beach, shuffle: false, songs: library)
        manager.editPlaylists(songs: library) {
            let id = $0.create(named: "Gym only")
            $0.add(ids("d"), to: id)
            $0.activate(id)
        }
        #expect(manager.songQueue.isEmpty)
        #expect(manager.hasLibrarySongs)
    }

    @Test func theCurrentSongKeepsPlayingWhenThePlaylistHasIt() {
        let manager = manager()
        manager.reloadQueue(newContext: .beach, shuffle: false, songs: library)
        manager.play(song: library[2])
        manager.seek(to: 3)
        manager.editPlaylists(songs: library) {
            let id = $0.create(named: "Trip")
            $0.add(ids("c"), to: id)
            $0.activate(id)
        }
        #expect(manager.currentSong === library[2])
        #expect(!manager.isPaused)
        #expect(manager.currentTime >= 3)
        manager.reloadQueue(newContext: .all, shuffle: false, songs: [])
    }

    @Test func anInactivePlaylistNeverChangesTheQueue() {
        let manager = manager()
        manager.reloadQueue(newContext: .beach, shuffle: false, songs: library)
        manager.editPlaylists(songs: library) {
            let id = $0.create(named: "Trip")
            $0.add(ids("c"), to: id)
        }
        #expect(names(manager) == ["b", "c", "a", "e"])
        #expect(manager.playlists.active == nil)
    }

    @Test func anEmptyPlaylistPlaysTheLibrary() {
        let manager = manager()
        defer { manager.reloadQueue(newContext: .all, shuffle: false, songs: []) }
        manager.reloadQueue(newContext: .beach, shuffle: false, songs: library)
        let id = manager.playlists.create(named: "Trip")
        manager.activate(playlist: id, songs: library)
        #expect(names(manager) == ["b", "c", "a", "e"])
        #expect(manager.playlists.active == nil)

        manager.playlists.add(ids("c"), to: id)
        manager.activate(playlist: id, songs: library)
        #expect(names(manager) == ["c"])
        manager.editPlaylists(songs: library) { $0.remove(library[2].listeningID, from: id) }
        #expect(names(manager) == ["b", "c", "a", "e"])
        #expect(manager.playlists.active == nil)
    }

    @Test func activatingAPlaylistQueuesAllOfItWhenNothingFitsTheContext() {
        let manager = manager()
        defer { manager.reloadQueue(newContext: .all, shuffle: false, songs: []) }
        manager.reloadQueue(newContext: .beach, shuffle: false, songs: library)
        let id = manager.playlists.create(named: "Gym only")
        manager.playlists.add(ids("d"), to: id)
        manager.activate(playlist: id, songs: library)
        #expect(names(manager) == ["d"])
        #expect(manager.currentContext == .beach)
    }

    @Test(arguments: [true, false])
    func activatingAPlaylistNeverPausesOrResumes(playing: Bool) {
        let manager = manager()
        defer { manager.reloadQueue(newContext: .all, shuffle: false, songs: []) }
        manager.reloadQueue(newContext: .beach, shuffle: false, songs: library)
        if playing { manager.musicPlayPause() }
        for songs in [ids("c"), ids("d"), ids("a", "d")] {
            let id = manager.playlists.create(named: "Trip")
            manager.playlists.add(songs, to: id)
            manager.activate(playlist: id, songs: library)
            #expect(manager.isPaused == !playing)
            #expect(manager.currentSong != nil)
            manager.activate(playlist: id, songs: library)
            #expect(manager.isPaused == !playing)
        }
    }

    @Test(arguments: [true, false])
    func playingAPlaylistAlwaysPlaysAndKeepsFollowingThePlace(playing: Bool) {
        let manager = manager()
        defer { manager.reloadQueue(newContext: .all, shuffle: false, songs: []) }
        manager.reloadQueue(newContext: .beach, shuffle: false, songs: library)
        if playing { manager.musicPlayPause() }
        let id = manager.playlists.create(named: "Trip")
        manager.playlists.add(ids("c", "d"), to: id)
        manager.play(playlist: id, songs: library)
        #expect(!manager.isPaused)
        #expect(manager.playlists.active?.id == id)
        #expect(names(manager) == ["c"])
        manager.play(playlist: id, songs: library)
        #expect(!manager.isPaused)
        manager.switchContext(to: .gym, songs: library, fadeDuration: 0)
        #expect(names(manager) == ["d"])
        #expect(!manager.isPaused)
    }

    @Test func aSavedPositionOutsideThePlaylistIsNotRestored() throws {
        let suite = "playlists-\(UUID().uuidString)"
        let store = try #require(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        store.set(["song": library[4].listeningID, "time": 2.0], forKey: AudioPlayerManager.positionKey)
        var playlists = PlaylistStore(store: store)
        let id = playlists.create(named: "Trip")
        playlists.add(ids("a", "b"), to: id)
        playlists.activate(id)
        let manager = manager(store: store)
        manager.reloadQueue(newContext: .beach, shuffle: false, songs: library)
        #expect(manager.currentSong?.songName == "b")
        #expect(names(manager) == ["b", "a"])
    }

    @Test func playlistsSurviveARelaunch() throws {
        let suite = "playlists-\(UUID().uuidString)"
        let store = try #require(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        var playlists = PlaylistStore(store: store)
        let first = playlists.create(named: "Run")
        playlists.add(ids("a", "b"), to: first)
        playlists.activate(first)
        playlists.rename(first, to: "Morning run")
        playlists.forget(library[0].listeningID)
        let second = playlists.create(named: "Focus")

        var reopened = PlaylistStore(store: store)
        #expect(reopened.all.map(\.name) == ["Morning run", "Focus"])
        #expect(reopened.all.first?.songIDs == ids("b"))
        #expect(reopened.activeID == first)
        reopened.delete(first)
        #expect(PlaylistStore(store: store).activeID == nil)
        #expect(PlaylistStore(store: store).all.map(\.id) == [second])
    }

    @Test func addingAppendsOnceAndThePlaylistKeepsItsOrder() {
        var playlists = PlaylistStore(store: nil)
        let id = playlists.create(named: "Trip")
        playlists.add(ids("d", "a"), to: id)
        playlists.add(ids("b", "a"), to: id)
        #expect(playlists[id]?.songIDs == ids("d", "a", "b"))
        #expect(playlists[id]?.members(of: library).map(\.songName) == ["d", "a", "b"])
    }

    @Test func movingASongChangesThePlaylistAndItsQueue() {
        let manager = manager()
        defer { manager.reloadQueue(newContext: .all, shuffle: false, songs: []) }
        let id = manager.playlists.create(named: "Trip")
        manager.playlists.add(ids("a", "e", "d"), to: id)
        manager.reloadQueue(newContext: .all, shuffle: false, songs: library)
        manager.activate(playlist: id, songs: library)
        #expect(names(manager) == ["a", "e"])
        manager.editPlaylists(songs: library) { $0.move(ids("a")[0], after: ids("e")[0], in: id) }
        #expect(manager.playlists[id]?.songIDs == ids("e", "a", "d"))
        #expect(names(manager) == ["e", "a"])
        manager.editPlaylists(songs: library) { $0.move(ids("d")[0], after: nil, in: id) }
        manager.editPlaylists(songs: library) { $0.move(ids("b")[0], after: nil, in: id) }
        #expect(manager.playlists[id]?.songIDs == ids("d", "e", "a"))
        #expect(manager.currentSong?.songName == "a")
    }

    @Test func storedSongsPlayInPlaylistOrder() throws {
        let container = try ModelContainer(for: Song.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library.forEach(container.mainContext.insert)
        try container.mainContext.save()
        let manager = manager()
        defer { manager.reloadQueue(newContext: .all, shuffle: false, songs: []) }
        let id = manager.playlists.create(named: "Trip")
        manager.playlists.add(ids("c", "b"), to: id)
        manager.reloadQueue(newContext: .beach, shuffle: false, songs: library)
        manager.activate(playlist: id, songs: library)
        #expect(names(manager) == ["c", "b"])
        manager.activate(playlist: nil, songs: library)
        #expect(names(manager) == ["b", "c", "a", "e"])
    }

    @Test func unreadablePlaylistsAreKeptWhenNewOnesAreSaved() throws {
        let suite = "playlists-\(UUID().uuidString)"
        let store = try #require(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let broken = Data("not playlists".utf8)
        store.set(broken, forKey: PlaylistStore.key)
        #expect(PlaylistStore.isUnreadable(in: store))
        var playlists = PlaylistStore(store: store)
        #expect(store.data(forKey: PlaylistStore.key) == broken)
        playlists.create(named: "New")
        #expect(!PlaylistStore.isUnreadable(in: store))
        #expect(PlaylistStore(store: store).all.map(\.name) == ["New"])
        let saved = store.persistentDomain(forName: suite) ?? [:]
        #expect(saved.contains { $0.key.hasPrefix("\(PlaylistStore.key).unreadable") && $0.value as? Data == broken })
    }
}
