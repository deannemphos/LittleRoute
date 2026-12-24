import Foundation

/// What a song's file says about where the song might fit.
struct SongTraits: Codable, Equatable, Sendable {
    var genre: String?
    var tempo: Double?
    /// In decibels below full scale. Nil for silence.
    var loudness: Double?
}

/// Up to three contexts for a song, or none when its traits say too little.
/// Never Streets or Towns, which nothing on the map can start.
enum ContextSuggester {
    static func contexts(for traits: SongTraits) -> [MusicContext] {
        let calm = (traits.loudness ?? 0) <= -24
        let lively = !calm && (traits.tempo.map { $0 >= 125 } ?? (traits.loudness.map { $0 >= -10 } ?? false))
        guard let match = traits.genre.flatMap(style(of:)) else { return calm ? [.home] : (lively ? [.gym] : []) }
        if calm { return match.usual.filter { ![.gym, .nightlife].contains($0) } }
        return lively && match.lifts ? [.gym] + match.usual : match.usual
    }

    private struct Style {
        let genres: [String]
        let usual: [MusicContext]
        /// A fast or loud song of this kind also suits the gym.
        var lifts = false
    }

    private static func style(of genre: String) -> Style? {
        let words = genre.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .filter { $0 != "and" && $0 != "n" }
        let text = " \(words.joined(separator: " ")) "
        return styles.first { style in style.genres.contains { text.contains(" \($0) ") } }
    }

    /// Narrow genres come before the broad ones they contain.
    private static let styles: [Style] = [
        Style(genres: ["comedy", "humor", "humour", "satire", "pranks", "speech", "spoken", "spoken word", "podcast",
                       "audiobook", "audiobooks", "sound clip", "sound effects", "noise"], usual: []),
        Style(genres: ["christmas", "holiday"], usual: [.snowy, .home]),
        Style(genres: ["trip hop", "lo fi", "lofi", "chillhop", "chillout", "chill", "downtempo"],
              usual: [.home, .work, .rainy]),
        Style(genres: ["metal", "metalcore", "deathcore", "hardcore", "punk", "industrial", "grunge", "hard rock"],
              usual: [.gym, .driving]),
        Style(genres: ["hip hop", "hiphop", "rap", "trap", "drill", "grime", "gangsta"], usual: [.gym, .city]),
        Style(genres: ["reggae", "reggaeton", "ska", "dancehall", "dance hall", "dub", "surf", "calypso", "soca"],
              usual: [.beach, .park]),
        Style(genres: ["bossa nova", "bossa"], usual: [.restaurant, .beach]),
        Style(genres: ["latin", "salsa", "samba", "merengue", "bachata", "cumbia", "tango"],
              usual: [.restaurant, .nightlife]),
        Style(genres: ["drum bass", "dnb", "jungle", "dubstep", "techno", "trance", "house", "rave", "club", "edm",
                       "dance", "eurodance", "disco", "eurodisco", "electro"], usual: [.nightlife, .gym]),
        Style(genres: ["jazz", "swing", "bebop", "big band", "lounge", "easy listening"], usual: [.restaurant, .rainy]),
        Style(genres: ["classical", "opera", "chamber music", "sonata", "symphony", "baroque"], usual: [.home, .work]),
        Style(genres: ["ambient", "new age", "meditative", "meditation"], usual: [.home, .work]),
        Style(genres: ["soul", "neo soul", "r b", "rnb", "rhythm blues", "funk", "slow jam"], usual: [.restaurant, .city]),
        Style(genres: ["blues", "country", "bluegrass", "americana", "southern rock"], usual: [.driving]),
        Style(genres: ["folk", "acoustic", "celtic", "singer songwriter"], usual: [.park, .mountain, .home]),
        Style(genres: ["electronic", "electronica", "synthpop", "synth pop", "synthwave", "new wave"],
              usual: [.city, .driving], lifts: true),
        Style(genres: ["indie", "alternative"], usual: [.city, .driving], lifts: true),
        Style(genres: ["rock"], usual: [.driving], lifts: true),
        Style(genres: ["pop", "k pop", "j pop", "top 40"], usual: [.store], lifts: true)
    ]
}
