import Foundation
import SwiftData
import os

/// Finishes the move to V6. Every step does nothing once done, so an interrupted launch
/// continues at the next one. The old values are never changed or removed.
enum LibraryUpgrade {
    static let playlistsKey = "playlists"
    private static let favoritesKey = "favoriteTracks"
    private static let playsKey = "recentPlays"
    private static let positionKey = "playbackPosition"
    private static let finishedKey = "libraryUpgradedToV6"

    static func finish(in container: ModelContainer, defaults: UserDefaults) throws {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        try identifySongs(in: context)
        if hasNamedReferences(in: defaults) {
            convertReferences(to: try context.fetch(FetchDescriptor<Song>()), in: defaults)
        }
        defaults.set(true, forKey: finishedKey)
    }

    // MARK: Store

    /// Copies the store before V6 first opens it. Nothing has it open yet, so the copy is whole.
    static func backUpStore(at store: URL, defaults: UserDefaults) {
        let files = FileManager.default
        let directory = store.deletingLastPathComponent()
        let backup = directory.appendingPathComponent("Library before V6", isDirectory: true)
        guard !defaults.bool(forKey: finishedKey), files.fileExists(atPath: store.path),
              !files.fileExists(atPath: backup.path) else { return }
        let partial = directory.appendingPathComponent("Library copy", isDirectory: true)
        try? files.removeItem(at: partial)
        do {
            try files.createDirectory(at: partial, withIntermediateDirectories: true)
            for suffix in ["", "-wal", "-shm"] {
                let name = store.lastPathComponent + suffix
                let file = directory.appendingPathComponent(name)
                guard files.fileExists(atPath: file.path) else { continue }
                try files.copyItem(at: file, to: partial.appendingPathComponent(name))
            }
            try files.moveItem(at: partial, to: backup)
        } catch {
            try? files.removeItem(at: partial)
            Log.migration.error("Could not copy the store before upgrading: \(String(describing: error), privacy: .private)")
        }
    }

    /// Saves every row at once, or none.
    static func identifySongs(in context: ModelContext) throws {
        let songs = try context.fetch(FetchDescriptor(predicate: #Predicate<Song> { $0.uuid == nil || $0.fileName == nil }))
        guard !songs.isEmpty else { return }
        for song in songs {
            if song.uuid == nil { song.uuid = UUID() }
            if song.fileName == nil { song.fileName = "\(song.songName).mp3" }
        }
        try context.save()
        Log.migration.notice("identified \(songs.count, privacy: .public) song(s)")
    }

    // MARK: Favorites, history, playlists and position

    private struct NamedPlaylist: Decodable {
        let id: UUID
        let name: String
        let songIDs: Set<String>
    }

    /// Playlists as V5 saved them, with file names for songs.
    static func playlists(from data: Data) throws -> [Playlist] {
        try JSONDecoder().decode([NamedPlaylist].self, from: data).map {
            Playlist(id: $0.id, name: $0.name, songIDs: Array($0.songIDs))
        }
    }

    private static func namedID(_ name: String, imported: Bool) -> String { (imported ? "import:" : "bundle:") + name }

    private static func isWaiting(_ old: String, for new: String, in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: old) != nil && defaults.object(forKey: new) == nil
    }

    private static func hasNamedReferences(in defaults: UserDefaults) -> Bool {
        isWaiting(favoritesKey, for: ListeningHistory.favoritesKey, in: defaults)
            || isWaiting(playsKey, for: ListeningHistory.playsKey, in: defaults)
            || isWaiting(playlistsKey, for: PlaylistStore.key, in: defaults)
            || isWaiting(positionKey, for: AudioPlayerManager.positionKey, in: defaults)
    }

    /// Each new value is written in one go, and its presence means that conversion is done.
    static func convertReferences(to songs: [Song], in defaults: UserDefaults) {
        guard !songs.isEmpty else { return }
        let byTitle = songs.sorted {
            let comparison = $0.title.localizedStandardCompare($1.title)
            return comparison == .orderedSame ? $0.songName < $1.songName : comparison == .orderedAscending
        }.map { (named: namedID($0.songName, imported: $0.isImported), id: $0.listeningID) }
        let ids = Dictionary(byTitle.map { ($0.named, $0.id) }, uniquingKeysWith: { first, _ in first })

        for (old, new) in [(favoritesKey, ListeningHistory.favoritesKey), (playsKey, ListeningHistory.playsKey)]
        where isWaiting(old, for: new, in: defaults) {
            guard let named = defaults.stringArray(forKey: old) else {
                Log.migration.error("Could not read \(old, privacy: .public); keeping it as it is")
                continue
            }
            let converted = named.compactMap { ids[$0] }
            defaults.set(converted, forKey: new)
            Log.migration.notice("\(old, privacy: .public): converted \(converted.count, privacy: .public) of \(named.count, privacy: .public)")
        }

        if isWaiting(playlistsKey, for: PlaylistStore.key, in: defaults) {
            do {
                guard let data = defaults.data(forKey: playlistsKey) else { throw CocoaError(.coderReadCorrupt) }
                // They had no order, so they keep the one the library showed them in.
                let converted = try playlists(from: data).map { playlist in
                    let members = Set(playlist.songIDs)
                    return Playlist(id: playlist.id, name: playlist.name,
                                    songIDs: byTitle.filter { members.contains($0.named) }.map { $0.id })
                }
                defaults.set(try JSONEncoder().encode(converted), forKey: PlaylistStore.key)
            } catch {
                Log.migration.error("Could not read the old playlists; keeping them as they are: \(String(describing: error), privacy: .private)")
            }
        }

        if isWaiting(positionKey, for: AudioPlayerManager.positionKey, in: defaults),
           let saved = defaults.dictionary(forKey: positionKey), let name = saved["name"] as? String,
           let imported = saved["imported"] as? Bool, let time = saved["time"] as? Double,
           let id = ids[namedID(name, imported: imported)] {
            defaults.set(["song": id, "time": time], forKey: AudioPlayerManager.positionKey)
        }
    }
}
