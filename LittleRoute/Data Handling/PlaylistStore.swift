import Foundation

/// A named set of songs. While one is active, contexts choose from its songs alone.
struct Playlist: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var songIDs: Set<String> = []

    func contains(_ song: Song) -> Bool { songIDs.contains(song.listeningID) }
}

struct PlaylistStore {
    private let store: UserDefaults?
    private(set) var all: [Playlist]
    /// The playlist that playback draws from. Never an empty one.
    private(set) var activeID: Playlist.ID?

    var active: Playlist? { self[activeID] }

    subscript(id: Playlist.ID?) -> Playlist? { all.first { $0.id == id } }

    init(store: UserDefaults?) {
        self.store = store
        all = store?.data(forKey: "playlists").flatMap { try? JSONDecoder().decode([Playlist].self, from: $0) } ?? []
        activeID = store?.string(forKey: "activePlaylist").flatMap(UUID.init)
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

    mutating func add(_ songIDs: Set<String>, to id: Playlist.ID) {
        update(id) { $0.songIDs.formUnion(songIDs) }
    }

    mutating func remove(_ songID: String, from id: Playlist.ID) {
        update(id) { $0.songIDs.remove(songID) }
    }

    mutating func delete(_ id: Playlist.ID) {
        all.removeAll { $0.id == id }
        save()
    }

    mutating func forget(_ songID: String) {
        for index in all.indices { all[index].songIDs.remove(songID) }
        save()
    }

    private mutating func update(_ id: Playlist.ID, _ change: (inout Playlist) -> Void) {
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        change(&all[index])
        save()
    }

    private mutating func save() {
        if activeID != nil, active?.songIDs.isEmpty != false { activate(nil) }
        guard let store, let data = try? JSONEncoder().encode(all) else { return }
        store.set(data, forKey: "playlists")
    }
}
