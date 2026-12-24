import Foundation
import SwiftData
import os

// MARK: - Adding a version
// 1. Copy the current Song into the newest version below, so that version stays fixed.
// 2. Add a SongSchemaVn that uses the live Song.
// 3. Add a stage to SongMigrationPlan. Use .custom when existing rows need rewriting.
// 4. Point makeModelContainer in LittleRouteApp at the new version.
//
// Never edit an old version, or existing stores will fail to open.
// Stages must use literal values, not live types that may change later.

// MARK: - V1: first release
enum SongSchemaV1: VersionedSchema {

    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [Self.Item.self, Self.Song.self]
    }

    // Unused, but part of the released store.
    @Model
    final class Item {
        var timestamp: Date

        init(timestamp: Date) {
            self.timestamp = timestamp
        }
    }

    @Model
    final class Song {
        var title: String
        var songName: String
        var artist: String? = nil
        var locations: [String]
        var populationMin: Int = 0
        var populationMax: Int = 1000000000

        init(title: String, songName: String, artist: String?, locations: [String], populationMin: Int?, populationMax: Int?) {
            self.title = title
            self.songName = songName.replacingOccurrences(of: ".mp3", with: "")
            self.artist = artist
            self.locations = locations
            self.populationMin = populationMin ?? self.populationMin
            self.populationMax = populationMax ?? self.populationMax
        }
    }
}

// MARK: - V2: Item removed
enum SongSchemaV2: VersionedSchema {

    static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [Self.Song.self]
    }

    @Model
    final class Song {
        var title: String
        var songName: String
        var artist: String? = nil
        var locations: [String]
        var populationMin: Int = 0
        var populationMax: Int = 1000000000

        init(title: String, songName: String, artist: String?, locations: [String], populationMin: Int?, populationMax: Int?) {
            self.title = title
            self.songName = songName.replacingOccurrences(of: ".mp3", with: "")
            self.artist = artist
            self.locations = locations
            self.populationMin = populationMin ?? self.populationMin
            self.populationMax = populationMax ?? self.populationMax
        }
    }
}

// MARK: - V3: isImported added
// `locations` holds display names such as "Gyms".
enum SongSchemaV3: VersionedSchema {

    static var versionIdentifier: Schema.Version { Schema.Version(3, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [Self.Song.self]
    }

    @Model
    final class Song {
        var title: String
        var songName: String
        var artist: String? = nil
        var locations: [String]
        var populationMin: Int = 0
        var populationMax: Int = 1000000000
        var isImported: Bool = false

        init(title: String, songName: String, artist: String?, locations: [String], populationMin: Int?, populationMax: Int?, isImported: Bool = false) {
            self.title = title
            self.songName = songName.replacingOccurrences(of: ".mp3", with: "")
            self.artist = artist
            self.locations = locations
            self.populationMin = populationMin ?? self.populationMin
            self.populationMax = populationMax ?? self.populationMax
            self.isImported = isImported
        }
    }
}

// MARK: - V4: locations holds storage keys
// Same columns as V3, so SwiftData cannot tell them apart and a stage between them crashes.
// The migration plan skips V3 and updates the tags before V5.
enum SongSchemaV4: VersionedSchema {

    static var versionIdentifier: Schema.Version { Schema.Version(4, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [Self.Song.self]
    }

    @Model
    final class Song {
        var title: String
        var songName: String
        var artist: String? = nil
        var locations: [String]
        var populationMin: Int = 0
        var populationMax: Int = 1000000000
        var isImported: Bool = false

        init(title: String, songName: String, artist: String?, locations: [String], populationMin: Int?, populationMax: Int?, isImported: Bool = false) {
            self.title = title
            self.songName = songName.replacingOccurrences(of: ".mp3", with: "")
            self.artist = artist
            self.locations = locations
            self.populationMin = populationMin ?? self.populationMin
            self.populationMax = populationMax ?? self.populationMax
            self.isImported = isImported
        }
    }
}

// MARK: - V5: songName is unique
enum SongSchemaV5: VersionedSchema {

    static var versionIdentifier: Schema.Version { Schema.Version(5, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [Self.Song.self]
    }

    @Model
    final class Song {
        var title: String
        @Attribute(.unique) var songName: String
        var artist: String? = nil
        var locations: [String]
        var populationMin: Int = 0
        var populationMax: Int = 1000000000
        var isImported: Bool = false

        init(title: String, songName: String, artist: String?, locations: [String], populationMin: Int?, populationMax: Int?, isImported: Bool = false) {
            self.title = title
            self.songName = songName.replacingOccurrences(of: ".mp3", with: "")
            self.artist = artist
            self.locations = locations
            self.populationMin = populationMin ?? self.populationMin
            self.populationMax = populationMax ?? self.populationMax
            self.isImported = isImported
        }
    }
}

// MARK: - V6: uuid, fileName and details read from the audio added, population removed
// The current version, so it uses the live Song.
enum SongSchemaV6: VersionedSchema {

    static var versionIdentifier: Schema.Version { Schema.Version(6, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [Song.self]
    }
}

// MARK: - Migration plan
enum SongMigrationPlan: SchemaMigrationPlan {

    static var schemas: [any VersionedSchema.Type] {
        [SongSchemaV1.self, SongSchemaV2.self, SongSchemaV4.self, SongSchemaV5.self,
         SongSchemaV6.self]
    }

    static var stages: [MigrationStage] {
        [migrateV1toV2, migrateV2toV4, migrateV4toV5, migrateV5toV6]
    }

    static let migrateV1toV2 = MigrationStage.lightweight(
        fromVersion: SongSchemaV1.self,
        toVersion: SongSchemaV2.self
    )

    // Custom so that existing rows get their isImported value.
    static let migrateV2toV4 = MigrationStage.custom(
        fromVersion: SongSchemaV2.self,
        toVersion: SongSchemaV4.self,
        willMigrate: nil,
        didMigrate: { context in
            try Self.backfillIsImported(in: context)
        }
    )

    // Runs in willMigrate because duplicates must be gone before songName becomes unique.
    static let migrateV4toV5 = MigrationStage.custom(
        fromVersion: SongSchemaV4.self,
        toVersion: SongSchemaV5.self,
        willMigrate: { context in
            try Self.rewriteLocationsAsContextKeys(in: context)
            try Self.collapseDuplicateSongNames(in: context)
        },
        didMigrate: nil
    )

    // A default UUID would give every row the same one, so rows are identified afterwards.
    // The app does this again at launch, because an interrupted stage does not run twice.
    static let migrateV5toV6 = MigrationStage.custom(
        fromVersion: SongSchemaV5.self,
        toVersion: SongSchemaV6.self,
        willMigrate: nil,
        didMigrate: { context in
            try LibraryUpgrade.identifySongs(in: context)
        }
    )

    // MARK: - V4 to V5: one row per songName

    // Merges rows that share a songName. Keeps the imported row if there is one, with every row's tags.
    // No mp3 files are deleted.
    private static func collapseDuplicateSongNames(in context: ModelContext) throws {
        let songs = try context.fetch(FetchDescriptor<SongSchemaV4.Song>())

        // Keeps fetch order so the result is the same every time.
        var order: [String] = []
        var groups: [String: [SongSchemaV4.Song]] = [:]
        for song in songs {
            if groups[song.songName] == nil { order.append(song.songName) }
            groups[song.songName, default: []].append(song)
        }

        var deleted = 0
        var collidingNames = 0

        for name in order {
            guard let group = groups[name], group.count > 1 else { continue }
            collidingNames += 1

            let survivor = group.first(where: \.isImported) ?? group[0]

            // The kept row's tags come first.
            var seen: Set<String> = []
            var merged: [String] = []
            for song in [survivor] + group {
                for key in song.locations where seen.insert(key).inserted {
                    merged.append(key)
                }
            }

            if merged != survivor.locations {
                survivor.locations = merged
            }

            for song in group where song !== survivor {
                context.delete(song)
                deleted += 1
            }
        }

        do {
            try context.save()
            // Logged even at zero, to show that the stage ran.
            Log.migration.notice("songName dedup: collapsed \(deleted, privacy: .public) duplicate row(s) across \(collidingNames, privacy: .public) name(s)")
        } catch {
            Log.migration.error("songName dedup: could not save, leaving \(deleted, privacy: .public) duplicate row(s) in place — the unique constraint may now refuse the migration: \(String(describing: error), privacy: .public)")
            throw error
        }
    }

    // MARK: - V3 to V4: display names to storage keys

    // The display names V3 saved. Do not update these when display names change.
    private static let v3DisplayNameToStorageKey: [String: String] = [
        "All": "all",
        "Gyms": "gym",
        "Restaurants": "restaurant",
        "Stores": "store",
        "Parks": "park",
        "Home": "home",
        "Work": "work",
        "Streets": "street",
        "Driving": "driving",
        "Beaches": "beach",
        "Mountains": "mountain",
        "Cities": "city",
        "Towns": "town",
        "Water": "water",
        "Rainy": "rainy",
        "Snowy": "snowy",
        "Traveling": "traveling"
    ]

    // Used to tell migrated tags from unknown ones.
    private static let v3StorageKeys: Set<String> = Set(v3DisplayNameToStorageKey.values)

    // Replaces display names with storage keys and removes duplicates. Unknown tags are kept.
    // Safe to run more than once.
    private static func rewriteLocationsAsContextKeys(in context: ModelContext) throws {
        let songs = try context.fetch(FetchDescriptor<SongSchemaV4.Song>())

        var rewritten = 0
        var unrecognised: Set<String> = []

        for song in songs {
            var seen: Set<String> = []
            var updated: [String] = []
            for stored in song.locations {
                let mapped = v3DisplayNameToStorageKey[stored]
                if mapped == nil, !v3StorageKeys.contains(stored) {
                    unrecognised.insert(stored)
                }
                let key = mapped ?? stored
                guard seen.insert(key).inserted else { continue }
                updated.append(key)
            }
            guard updated != song.locations else { continue }
            song.locations = updated
            rewritten += 1
        }

        if !unrecognised.isEmpty {
            Log.migration.notice("context key migration: kept \(unrecognised.count, privacy: .public) distinct tag(s) naming no context, verbatim: \(String(describing: unrecognised.sorted()), privacy: .public)")
        }

        do {
            try context.save()
            // Logged even at zero, to show that the stage ran.
            Log.migration.notice("context key migration: rewrote tags on \(rewritten, privacy: .public) of \(songs.count, privacy: .public) songs")
        } catch {
            Log.migration.error("context key migration: could not save, leaving every tag in its old spelling: \(String(describing: error), privacy: .public)")
            throw error
        }
    }

    // MARK: - V2 to V4: isImported

    // Marks a song as imported if its mp3 is in the imported music folder.
    private static func backfillIsImported(in context: ModelContext) throws {
        let songs = try context.fetch(FetchDescriptor<SongSchemaV4.Song>())

        let importedDirectory = AudioPlayerManager.importedMusicDirectory
        var flagged = 0

        for song in songs {
            let file = importedDirectory.appendingPathComponent("\(song.songName).mp3")
            guard FileManager.default.fileExists(atPath: file.path) else { continue }
            song.isImported = true
            flagged += 1
        }

        do {
            try context.save()
            // Logged even at zero, to show that the stage ran.
            Log.migration.notice("isImported backfill: flagged \(flagged, privacy: .public) of \(songs.count, privacy: .public) songs as imported")
        } catch {
            Log.migration.error("isImported backfill: could not save, leaving every flag at its default: \(String(describing: error), privacy: .public)")
            throw error
        }
    }
}
