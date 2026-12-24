import Foundation

struct LibraryAlbum: Hashable, Comparable, Sendable {
    let title: String
    let artist: String?
    static let unknown = Self(title: "Unknown Album", artist: nil)

    static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.title != rhs.title { return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending }
        return (lhs.artist ?? "") < (rhs.artist ?? "")
    }
}

extension Song {
    var libraryAlbum: LibraryAlbum {
        guard let album else { return .unknown }
        return LibraryAlbum(title: album, artist: albumArtist ?? (artist == Self.unknownArtist ? nil : artist))
    }

    /// Songs without a track number come last, by title.
    static func inTrackOrder(_ first: Song, _ second: Song) -> Bool {
        let (left, right) = (first.trackNumber ?? .max, second.trackNumber ?? .max)
        return left == right ? first.title.localizedStandardCompare(second.title) == .orderedAscending : left < right
    }
}
