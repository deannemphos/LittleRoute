import SwiftData
import AVFoundation

// The current stored model. Changing a stored property needs a new version in SongSchema.swift.
@Model
final class Song {
    var title: String

    // The audio file's name without its extension. Inserting a duplicate updates the existing row.
    @Attribute(.unique) var songName: String
    var artist: String? = nil

    // MusicContext storage keys. Use isTagged and setTagged instead of editing this directly.
    var locations: [String]
    // @TODO: set the population range from the location automatically
    var populationMin: Int = 0 // smallest area population the song plays in
    var populationMax: Int = 1000000000 // largest area population the song plays in

    // True for songs the user imported, false for songs bundled with the app.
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
