import AVFoundation
import Foundation
import os

struct LibraryAlbum: Hashable, Comparable, Sendable {
    let title: String
    let artist: String?
    static let unknown = Self(title: "Unknown Album", artist: nil)

    static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.title != rhs.title { return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending }
        return (lhs.artist ?? "") < (rhs.artist ?? "")
    }
}

actor AlbumIndex {
    static let shared = AlbumIndex()
    private var cache: [String: (modified: Date, album: LibraryAlbum)] = [:]

    func read(_ names: [String]) async -> [String: LibraryAlbum] {
        let directory = AudioPlayerManager.importedMusicDirectory
        let current = Set(names)
        cache = cache.filter { current.contains($0.key) }
        var result: [String: LibraryAlbum] = [:]
        for name in names {
            if Task.isCancelled { break }
            guard let url = AudioPlayerManager.importedURL(named: name, in: directory) else {
                Log.library.error("Invalid imported song name in album index")
                result[name] = .unknown
                continue
            }
            do {
                let modified = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                if let cached = cache[name], cached.modified == modified {
                    result[name] = cached.album
                    continue
                }
                let album = try await Self.album(at: url)
                if let modified { cache[name] = (modified, album) }
                result[name] = album
            } catch is CancellationError {
                break
            } catch {
                Log.library.error("Album metadata unavailable; grouping under Unknown Album")
                result[name] = .unknown
            }
        }
        return result
    }

    static func album(at url: URL) async throws -> LibraryAlbum {
        let items = try await AVURLAsset(url: url).load(.metadata)
        func text(_ identifier: AVMetadataIdentifier) async throws -> String? {
            guard let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: identifier).first,
                  let value = try await item.load(.stringValue)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty else { return nil }
            return value
        }
        guard let title = try await text(.commonIdentifierAlbumName) else { return .unknown }
        for albumArtist in [AVMetadataIdentifier.id3MetadataBand, .iTunesMetadataAlbumArtist] {
            if let artist = try await text(albumArtist) { return LibraryAlbum(title: title, artist: artist) }
        }
        return try await LibraryAlbum(title: title, artist: text(.commonIdentifierArtist))
    }
}
