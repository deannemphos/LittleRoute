import Foundation

/// Favorites and recent plays, as `Song.listeningID`s.
struct ListeningHistory {
    static let favoritesKey = "favoriteSongIDs"
    static let playsKey = "recentSongIDs"
    private let store: UserDefaults?
    private(set) var favorites: Set<String>
    private(set) var plays: [String]
    static let limit = 50

    init(store: UserDefaults?) {
        self.store = store
        favorites = Set(store?.stringArray(forKey: Self.favoritesKey) ?? [])
        plays = Array((store?.stringArray(forKey: Self.playsKey) ?? []).prefix(Self.limit))
    }

    mutating func toggleFavorite(_ id: String) {
        favorites.formSymmetricDifference([id])
        store?.set(Array(favorites), forKey: Self.favoritesKey)
    }

    mutating func record(_ id: String) {
        plays.insert(id, at: 0)
        if plays.count > Self.limit { plays.removeLast() }
        store?.set(plays, forKey: Self.playsKey)
    }

    mutating func forget(_ id: String) {
        if favorites.contains(id) { toggleFavorite(id) }
        plays.removeAll { $0 == id }
        store?.set(plays, forKey: Self.playsKey)
    }

    mutating func clearPlays() {
        plays.removeAll()
        store?.set(plays, forKey: Self.playsKey)
    }

    func shuffled<T>(_ tracks: [T], current: String? = nil, id: (T) -> String) -> [T] {
        let recent = plays.prefix(5)
        var queue: [T] = []
        queue.reserveCapacity(tracks.count)
        var deferred: [(Int, T)] = []
        for track in tracks {
            let key = id(track)
            if key != current, let index = recent.firstIndex(of: key) {
                deferred.append((index, track))
            } else {
                queue.append(track)
            }
        }
        queue.shuffle()
        if let current, let index = queue.firstIndex(where: { id($0) == current }) {
            queue.swapAt(0, index)
        }
        queue.append(contentsOf: deferred.sorted { $0.0 > $1.0 }.map(\.1))
        return queue
    }
}
