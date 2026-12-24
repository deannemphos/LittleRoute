import Foundation
import Observation
import SwiftData

extension Song {
    var hasOnlyAll: Bool { locations == [MusicContext.all.storageKey] }
}

/// Suggested contexts waiting for a yes. Nothing here is saved to a song until `SongTagging` adds it.
@MainActor
@Observable
final class ContextSuggestions {
    /// An empty list means the song was read and has nothing left to suggest.
    private var offers: [PersistentIdentifier: [MusicContext]] = [:]
    @ObservationIgnored private let cache: SongTraitsCache

    init(cache: SongTraitsCache = .shared) { self.cache = cache }

    func find(for songs: [Song], in directory: URL) async {
        let waiting = songs.filter { isWaiting($0) }
        guard !waiting.isEmpty else { return }
        let known = await cache.known(waiting.compactMap(\.contentHash))
        var unread: [Song] = []
        var read: [(Song, SongTraits)] = []
        for song in waiting {
            if let traits = song.contentHash.flatMap({ known[$0] }) { read.append((song, traits)) } else { unread.append(song) }
        }
        offer(read)
        let files = unread.compactMap { song in
            AudioPlayerManager.url(for: song, in: directory).map {
                SongTraitsCache.File(id: song.persistentModelID, hash: song.contentHash, url: $0)
            }
        }
        for start in stride(from: 0, to: files.count, by: 6) {
            guard !Task.isCancelled else { break }
            let found = await cache.read(Array(files[start..<min(start + 6, files.count)]))
            offer(unread.compactMap { song in found[song.persistentModelID].map { (song, $0) } })
        }
        await cache.save()
    }

    /// Only a song with nothing but All is offered anything, and only once.
    func offer(_ read: [(Song, SongTraits)]) {
        var next = offers
        for (song, traits) in read where isWaiting(song) {
            next[song.persistentModelID] = ContextSuggester.contexts(for: traits)
        }
        if next != offers { offers = next }
    }

    private func isWaiting(_ song: Song) -> Bool {
        song.modelContext != nil && song.hasOnlyAll && offers[song.persistentModelID] == nil
    }

    func contexts(for song: Song) -> [MusicContext] {
        (offers[song.persistentModelID] ?? []).filter { !song.isTagged($0) }
    }

    func additions(for songs: [Song]) -> [SongTagging.Change] {
        songs.compactMap { song in
            let offered = contexts(for: song)
            return offered.isEmpty ? nil : SongTagging.Change(song: song, contexts: offered)
        }
    }

    func settle(_ context: MusicContext, for songs: [Song]) {
        for song in songs { offers[song.persistentModelID]?.removeAll { $0 == context } }
    }

    func settle(_ songs: [Song]) {
        for song in songs where offers[song.persistentModelID] != nil { offers[song.persistentModelID] = [] }
    }
}
