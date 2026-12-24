import Foundation
import SwiftData

// The current stored model. Changing a stored property needs a new version in SongSchema.swift.
@Model
final class Song {
    // Favorites, history, playlists and the saved position refer to this. Not unique in the store,
    // where inserting a duplicate would overwrite the first song. Optional because an upgraded row
    // starts without one until LibraryUpgrade has run.
    var uuid: UUID?
    var title: String

    // The audio file's name without its extension. Inserting a duplicate updates the existing row.
    @Attribute(.unique) var songName: String
    var fileName: String?
    var artist: String? = nil
    var album: String?
    var albumArtist: String?
    var trackNumber: Int?

    // In seconds. Nil until LibraryBackfill has read the file.
    var duration: Double?
    // SHA-256 of the whole audio file.
    var contentHash: String?

    // MusicContext storage keys. Use isTagged and setTagged instead of editing this directly.
    var locations: [String]

    // True for songs the user imported, false for songs bundled with the app.
    var isImported: Bool = false

    init(uuid: UUID = UUID(), title: String, songName: String, fileName: String? = nil, artist: String?,
         locations: [String], isImported: Bool = false) {
        self.uuid = uuid
        self.title = title
        self.songName = songName
        self.fileName = fileName ?? "\(songName).mp3"
        self.artist = artist
        self.locations = locations
        self.isImported = isImported
    }
}

// MARK: - Identity and audio
extension Song {
    static let unknownArtist = "Unknown Artist"

    var listeningID: String { uuid?.uuidString ?? songName }

    var audioFileName: String { fileName ?? "\(songName).mp3" }

    /// Saves what was read from the audio file. Title and artist are left to the caller.
    func describe(with file: AudioFile) {
        duration = file.duration
        contentHash = file.contentHash
        guard !file.tagsFailed else { return }
        album = file.album
        albumArtist = file.albumArtist
        trackNumber = file.trackNumber
    }

    func clearDescription() {
        (duration, contentHash, album, albumArtist, trackNumber) = (nil, nil, nil, nil, nil)
    }
}

// MARK: - Context tags
extension Song {

    func isTagged(_ context: MusicContext) -> Bool {
        locations.contains(context.storageKey)
    }

    // Adds or removes a tag. The caller saves.
    func setTagged(_ context: MusicContext, _ tagged: Bool) {
        let key = context.storageKey
        if tagged {
            guard !locations.contains(key) else { return }
            locations.append(key)
        } else {
            locations.removeAll { $0 == key }
        }
    }

    // The song's contexts, in stored order. Unknown keys are skipped but stay in `locations`.
    var taggedContexts: [MusicContext] {
        locations.compactMap { MusicContext(storageKey: $0) }
    }
}
