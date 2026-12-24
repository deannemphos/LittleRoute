import Foundation
import SwiftData
import Testing
@testable import LittleRoute

@MainActor
@Suite(.serialized)
struct LibraryUpgradeTests {
    private struct Fixture {
        let directory: URL
        let store: URL
        let suite = "upgrade-\(UUID().uuidString)"
        let defaults: UserDefaults
        let playlistID = UUID()

        /// A V5 library as the app left it on disk, with everything that refers to songs by name.
        @MainActor
        init() throws {
            directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("LittleRoute-upgrade-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            store = directory.appendingPathComponent("library.store")
            defaults = try #require(UserDefaults(suiteName: suite))

            let schema = Schema(versionedSchema: SongSchemaV5.self)
            let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: store)])
            let rows: [(title: String, name: String, tags: [String], imported: Bool)] = [
                ("Zebra", "01 Intro", ["gym", "legacy-tag"], true),
                ("Apple", "mix.mp3.edit", ["beach", "all"], true),
                ("Bundled", "bundled", [], false)
            ]
            for row in rows {
                let song = SongSchemaV5.Song(title: row.title, songName: row.name, artist: "Artist", locations: row.tags,
                                             populationMin: 5, populationMax: 10, isImported: row.imported)
                // The initializer removes every ".mp3", as the importer then put back.
                song.songName = row.name
                container.mainContext.insert(song)
            }
            try container.mainContext.save()

            defaults.set(["import:01 Intro", "bundle:bundled", "import:deleted"], forKey: "favoriteTracks")
            defaults.set(["import:mix.mp3.edit", "import:01 Intro", "import:mix.mp3.edit"], forKey: "recentPlays")
            defaults.set(try oldPlaylists(), forKey: "playlists")
            defaults.set(playlistID.uuidString, forKey: "activePlaylist")
            defaults.set(["name": "01 Intro", "imported": true, "time": 42.5], forKey: "playbackPosition")
        }

        func oldPlaylists() throws -> Data {
            let playlist: [String: Any] = ["id": playlistID.uuidString, "name": "Trip",
                                           "songIDs": ["import:01 Intro", "import:mix.mp3.edit"]]
            return try JSONSerialization.data(withJSONObject: [playlist])
        }

        @MainActor
        func open() throws -> ModelContainer {
            let schema = Schema(versionedSchema: SongSchemaV6.self)
            return try ModelContainer(for: schema, migrationPlan: SongMigrationPlan.self,
                                      configurations: [ModelConfiguration(schema: schema, url: store)])
        }

        @MainActor
        func songs(in container: ModelContainer) throws -> [String: Song] {
            let songs = try container.mainContext.fetch(FetchDescriptor<Song>())
            return Dictionary(songs.map { ($0.songName, $0) }, uniquingKeysWith: { first, _ in first })
        }

        func cleanUp() {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
    }

    @Test func aV5StoreKeepsItsRowsAndGivesEachItsOwnIdentity() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        var first: [String: UUID?] = [:]
        do {
            let container = try fixture.open()
            let songs = try fixture.songs(in: container)
            #expect(songs.count == 3)
            #expect(Set(songs.values.compactMap(\.uuid)).count == 3)
            let intro = try #require(songs["01 Intro"])
            #expect(intro.title == "Zebra" && intro.artist == "Artist" && intro.isImported)
            #expect(intro.locations == ["gym", "legacy-tag"])
            #expect(intro.fileName == "01 Intro.mp3")
            #expect(intro.duration == nil && intro.contentHash == nil)
            #expect(songs["mix.mp3.edit"]?.fileName == "mix.mp3.edit.mp3")
            #expect(songs["mix.mp3.edit"]?.locations == ["beach", "all"])
            #expect(songs["bundled"]?.isImported == false)
            first = songs.mapValues(\.uuid)
        }
        let reopened = try fixture.open()
        #expect(try fixture.songs(in: reopened).mapValues(\.uuid) == first)
    }

    @Test func everythingNamedMovesToTheSameSongsAndTheOldValuesStay() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let old = ["favoriteTracks", "recentPlays", "playlists", "playbackPosition"]
        let before = old.map { fixture.defaults.object(forKey: $0) as? NSObject }
        let container = try fixture.open()
        try LibraryUpgrade.finish(in: container, defaults: fixture.defaults)

        let songs = try fixture.songs(in: container)
        let intro = try #require(songs["01 Intro"]).listeningID
        let mix = try #require(songs["mix.mp3.edit"]).listeningID
        let bundled = try #require(songs["bundled"]).listeningID
        let history = ListeningHistory(store: fixture.defaults)
        #expect(history.favorites == [intro, bundled])
        #expect(history.plays == [mix, intro, mix])
        let playlists = PlaylistStore(store: fixture.defaults)
        #expect(playlists.active?.id == fixture.playlistID)
        #expect(playlists.active?.name == "Trip")
        #expect(playlists.active?.songIDs == [mix, intro])
        let position = fixture.defaults.dictionary(forKey: AudioPlayerManager.positionKey)
        #expect(position?["song"] as? String == intro)
        #expect(position?["time"] as? Double == 42.5)
        #expect(old.map { fixture.defaults.object(forKey: $0) as? NSObject } == before)
    }

    @Test func aSecondRunNeverUndoesLaterChanges() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let container = try fixture.open()
        try LibraryUpgrade.finish(in: container, defaults: fixture.defaults)
        var history = ListeningHistory(store: fixture.defaults)
        for favorite in history.favorites { history.toggleFavorite(favorite) }
        history.clearPlays()
        var playlists = PlaylistStore(store: fixture.defaults)
        playlists.delete(fixture.playlistID)
        try LibraryUpgrade.finish(in: container, defaults: fixture.defaults)
        #expect(ListeningHistory(store: fixture.defaults).favorites.isEmpty)
        #expect(ListeningHistory(store: fixture.defaults).plays.isEmpty)
        #expect(PlaylistStore(store: fixture.defaults).all.isEmpty)
    }

    @Test func anInterruptedRunContinuesWhereItStopped() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let container = try fixture.open()
        let songs = try fixture.songs(in: container)
        let mix = try #require(songs["mix.mp3.edit"])
        let kept = mix.uuid
        songs["01 Intro"]?.uuid = nil
        songs["01 Intro"]?.fileName = nil
        try container.mainContext.save()
        fixture.defaults.set([mix.listeningID], forKey: ListeningHistory.favoritesKey)

        try LibraryUpgrade.finish(in: container, defaults: fixture.defaults)
        let stored = try ModelContext(container).fetch(FetchDescriptor<Song>())
        let intro = try #require(stored.first { $0.songName == "01 Intro" })
        #expect(intro.uuid != nil && intro.fileName == "01 Intro.mp3")
        #expect(stored.first { $0.songName == "mix.mp3.edit" }?.uuid == kept)
        #expect(ListeningHistory(store: fixture.defaults).favorites == [mix.listeningID])
        #expect(ListeningHistory(store: fixture.defaults).plays.contains(intro.listeningID))
        #expect(PlaylistStore(store: fixture.defaults).all.first?.songIDs.count == 2)
    }

    @Test func unreadableOldPlaylistsAreLeftAloneAndReported() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let broken = Data("not playlists".utf8)
        fixture.defaults.set(broken, forKey: "playlists")
        let container = try fixture.open()
        try LibraryUpgrade.finish(in: container, defaults: fixture.defaults)
        #expect(PlaylistStore.isUnreadable(in: fixture.defaults))
        #expect(fixture.defaults.object(forKey: PlaylistStore.key) == nil)
        #expect(ListeningHistory(store: fixture.defaults).favorites.count == 2)

        fixture.defaults.set(try fixture.oldPlaylists(), forKey: "playlists")
        try LibraryUpgrade.finish(in: container, defaults: fixture.defaults)
        #expect(!PlaylistStore.isUnreadable(in: fixture.defaults))
        #expect(PlaylistStore(store: fixture.defaults).all.first?.songIDs.count == 2)
    }

    @Test func anEmptyLibraryConvertsNothing() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        LibraryUpgrade.convertReferences(to: [], in: fixture.defaults)
        for key in [ListeningHistory.favoritesKey, ListeningHistory.playsKey, PlaylistStore.key, AudioPlayerManager.positionKey] {
            #expect(fixture.defaults.object(forKey: key) == nil)
        }
    }

    @Test func theOldStoreIsCopiedOnceBeforeItIsUpgraded() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let copy = fixture.directory.appendingPathComponent("Library before V6/library.store")
        LibraryUpgrade.backUpStore(at: fixture.store, defaults: fixture.defaults)
        let copied = try Data(contentsOf: copy)
        #expect(!copied.isEmpty)
        try LibraryUpgrade.finish(in: try fixture.open(), defaults: fixture.defaults)
        LibraryUpgrade.backUpStore(at: fixture.store, defaults: fixture.defaults)
        #expect(try Data(contentsOf: copy) == copied)

        try FileManager.default.removeItem(at: copy.deletingLastPathComponent())
        LibraryUpgrade.backUpStore(at: fixture.store, defaults: fixture.defaults)
        #expect(!FileManager.default.fileExists(atPath: copy.path))
    }
}
