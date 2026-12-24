#if DEBUG
import Foundation
import SwiftData

/// The design's sample songs with silent audio, in a temporary store, for screenshots and UI tests.
///
/// `--ui-testing --sample-library [--context beach] [--playing]` starts with a library.
/// `--ui-testing --sample-import` imports a few files at launch, with or without one.
enum SampleLibrary {
    private static func has(_ argument: String) -> Bool {
        PlaybackCoordinator.isTesting && ProcessInfo.processInfo.arguments.contains(argument)
    }

    static let hasLibrary = has("--sample-library")
    static let hasImport = has("--sample-import")
    static let isRequested = hasLibrary || hasImport

    static var requestedContext: MusicContext? {
        let arguments = ProcessInfo.processInfo.arguments
        guard PlaybackCoordinator.isTesting, let flag = arguments.firstIndex(of: "--context"),
              arguments.indices.contains(flag + 1) else { return nil }
        return MusicContext(storageKey: arguments[flag + 1])
    }

    static let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("SampleMusic", isDirectory: true)

    private struct Sample {
        let title: String
        let artist: String
        let cover: String
        let seconds: Int
        let contexts: String
    }

    private static let samples = [
        Sample(title: "Tidewater Radio", artist: "Marrow Coast", cover: "tidewater", seconds: 214, contexts: "beach water all driving"),
        Sample(title: "Last Bus, Upper Deck", artist: "Ines Falk", cover: "nightbus", seconds: 187, contexts: "city nightlife street rainy"),
        Sample(title: "Peach Weather", artist: "The Lido Club", cover: "peach", seconds: 201, contexts: "beach park restaurant town"),
        Sample(title: "Gravel", artist: "Otto Ganz", cover: "gravel", seconds: 243, contexts: "gym driving mountain all"),
        Sample(title: "Orchard Steps", artist: "Wren Aldous", cover: "orchard", seconds: 176, contexts: "park home town beach"),
        Sample(title: "Carrier Wave", artist: "Static Hotel", cover: "static", seconds: 262, contexts: "work traveling nightlife store"),
        Sample(title: "Slow Ferry", artist: "Marrow Coast", cover: "ferry", seconds: 231, contexts: "water beach traveling rainy"),
        Sample(title: "Sundial", artist: "Pilar Voss", cover: "sundial", seconds: 194, contexts: "driving park beach restaurant"),
        Sample(title: "Harbour Lights Out", artist: "Ines Falk", cover: "harbor", seconds: 222, contexts: "water nightlife city beach"),
        Sample(title: "Postcard, No Stamp", artist: "The Lido Club", cover: "postcard", seconds: 168, contexts: "traveling town all beach"),
        Sample(title: "Two Left Skis", artist: "Wren Aldous", cover: "gravel", seconds: 205, contexts: "snowy mountain home"),
        Sample(title: "Office Fern", artist: "Otto Ganz", cover: "orchard", seconds: 159, contexts: "work home"),
        Sample(title: "Double Espresso Set", artist: "Static Hotel", cover: "nightbus", seconds: 238, contexts: "gym nightlife driving city"),
        Sample(title: "Corner Table", artist: "Pilar Voss", cover: "peach", seconds: 190, contexts: "restaurant city park")
    ]

    static func cover(for songName: String) -> String? {
        isRequested ? samples.first { $0.title == songName }?.cover : nil
    }

    @MainActor
    static func importFiles(into modelContext: ModelContext, audio: AudioPlayerManager) async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SampleImports", isDirectory: true)
        // Lengths differ because equal silence would be a duplicate. Slow Ferry is one on purpose.
        let files = hasLibrary ? [("Low Cloud Hotel", 180), ("Third Encore", 181), ("Salt on the Dash", 182),
                                  ("Window Seat", 183), ("Slow Ferry", 231)]
            : samples.map { ($0.title, $0.seconds) }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let songs = try files.map { title, seconds in
                let song = folder.appendingPathComponent("\(title).mp3")
                try silence(seconds: seconds).write(to: song)
                return song
            }
            let other = folder.appendingPathComponent("Harbour demo.ogg")
            try Data().write(to: other)
            await audio.importSongs(from: [other] + songs, modelContext: modelContext)
        } catch {
            assertionFailure("Sample import: \(error)")
        }
    }

    @MainActor
    static func install(in modelContext: ModelContext, audio: AudioPlayerManager) {
        do {
            if hasImport, FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.removeItem(at: directory)
            }
            guard hasLibrary else { return }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let songs = try samples.map { sample in
                let file = directory.appendingPathComponent("\(sample.title).mp3")
                if !FileManager.default.fileExists(atPath: file.path) {
                    try silence(seconds: sample.seconds).write(to: file)
                }
                let song = Song(title: sample.title, songName: sample.title, artist: sample.artist,
                                locations: sample.contexts.components(separatedBy: " "), isImported: true)
                song.duration = Double(sample.seconds)
                modelContext.insert(song)
                return song
            }
            try modelContext.save()
            let context = requestedContext ?? .beach
            audio.playlists = PlaylistStore(store: nil)
            UserDefaults.standard.removeObject(forKey: AudioPlayerManager.positionKey)
            audio.reloadQueue(newContext: context, shuffle: false, songs: songs)
            if let first = songs.first(where: { $0.isTagged(context) }), audio.currentSong !== first {
                audio.play(song: first)
                audio.musicPlayPause()
            }
            audio.seek(to: 31)
            if ProcessInfo.processInfo.arguments.contains("--playing"), audio.isPaused { audio.musicPlayPause() }
        } catch {
            assertionFailure("Sample library: \(error)")
        }
    }

    /// Empty MPEG-1 Layer III frames: 32 kbps, 44.1 kHz, mono.
    private static func silence(seconds: Int) -> Data {
        var frame = Data([0xff, 0xfb, 0x10, 0xc4])
        frame.append(Data(repeating: 0, count: 100))
        let count = (44_100 * seconds + 1_151) / 1_152
        return (0..<count).reduce(into: Data(capacity: count * frame.count)) { data, _ in data.append(frame) }
    }
}
#endif
