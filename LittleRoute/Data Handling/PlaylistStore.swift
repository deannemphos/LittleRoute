import Foundation
import os

/// A named list of songs. While one is active, contexts choose from its songs alone.
struct Playlist: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    /// `Song.listeningID`s in playing order, each once.
    var songIDs: [String] = []

    /// Its songs in the library, in playlist order.
    func members(of library: [Song]) -> [Song] {
        let songs = Dictionary(library.map { ($0.listeningID, $0) }, uniquingKeysWith: { first, _ in first })
        return songIDs.compactMap { songs[$0] }
    }
}

struct PlaylistStore {
    static let key = "orderedPlaylists"
    private let store: UserDefaults?
    private(set) var all: [Playlist]
    /// The playlist that playback draws from. Never an empty one.
    private(set) var activeID: Playlist.ID?
    /// Saved playlists that could not be decoded. Saving moves them aside instead of over them.
    private var unreadable: Data?

    var active: Playlist? { self[activeID] }

    subscript(id: Playlist.ID?) -> Playlist? { all.first { $0.id == id } }

    init(store: UserDefaults?) {
        self.store = store
        let data = store?.data(forKey: Self.key)
        do {
            all = try data.map { try JSONDecoder().decode([Playlist].self, from: $0) } ?? []
        } catch {
            all = []
            unreadable = data
            Log.library.error("Playlists unreadable; keeping them aside: \(String(describing: error), privacy: .private)")
        }
        activeID = store?.string(forKey: "activePlaylist").flatMap(UUID.init)
    }

    /// True while saved playlists exist, from this version or an older one, that cannot be decoded.
    static func isUnreadable(in store: UserDefaults) -> Bool {
        if let data = store.data(forKey: key) { return (try? JSONDecoder().decode([Playlist].self, from: data)) == nil }
        guard let data = store.data(forKey: LibraryUpgrade.playlistsKey) else { return false }
        return (try? LibraryUpgrade.playlists(from: data)) == nil
    }

    /// Nil or an empty playlist plays from the whole library.
    mutating func activate(_ id: Playlist.ID?) {
        activeID = self[id]?.songIDs.isEmpty == false ? id : nil
        store?.set(activeID?.uuidString, forKey: "activePlaylist")
    }

    @discardableResult
    mutating func create(named name: String) -> Playlist.ID {
        let playlist = Playlist(name: name)
        all.append(playlist)
        save()
        return playlist.id
    }

    mutating func rename(_ id: Playlist.ID, to name: String) {
        update(id) { $0.name = name }
    }

    /// Adds to the end, in the order given.
    mutating func add(_ songIDs: [String], to id: Playlist.ID) {
        update(id) { playlist in
            for songID in songIDs where !playlist.songIDs.contains(songID) { playlist.songIDs.append(songID) }
        }
    }

    mutating func remove(_ songID: String, from id: Playlist.ID) {
        update(id) { $0.songIDs.removeAll { $0 == songID } }
    }

    /// Moves a song to just after another, or to the front for nil.
    mutating func move(_ songID: String, after previousID: String?, in id: Playlist.ID) {
        guard songID != previousID, self[id]?.songIDs.contains(songID) == true else { return }
        update(id) { playlist in
            playlist.songIDs.removeAll { $0 == songID }
            let previous = previousID.flatMap { playlist.songIDs.firstIndex(of: $0) }
            playlist.songIDs.insert(songID, at: previous.map { $0 + 1 } ?? 0)
        }
    }

    mutating func delete(_ id: Playlist.ID) {
        all.removeAll { $0.id == id }
        save()
    }

    mutating func forget(_ songID: String) {
        guard all.contains(where: { $0.songIDs.contains(songID) }) else { return }
        for index in all.indices { all[index].songIDs.removeAll { $0 == songID } }
        save()
    }

    private mutating func update(_ id: Playlist.ID, _ change: (inout Playlist) -> Void) {
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        change(&all[index])
        save()
    }

    private mutating func save() {
        if activeID != nil, active?.songIDs.isEmpty != false { activate(nil) }
        guard let store else { return }
        do {
            let data = try JSONEncoder().encode(all)
            if let unreadable {
                store.set(unreadable, forKey: "\(Self.key).unreadable.\(UUID().uuidString)")
                self.unreadable = nil
            }
            store.set(data, forKey: Self.key)
        } catch {
            Log.library.error("Playlists not saved: \(String(describing: error), privacy: .private)")
        }
    }
}
