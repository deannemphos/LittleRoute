import Foundation
import SwiftData
import Testing
import UIKit
@testable import LittleRoute

@MainActor
@Suite(.serialized)
struct SongIdentityTests {
    private func song(_ name: String, in fixture: ImportFixture) throws -> Song? {
        try fixture.storedSongs().first { $0.songName == name }
    }

    @Test func aSecondAlbumsIntroIsANewSongAndTheFirstIsUntouched() async throws {
        let fixture = try ImportFixture()
        let manager = fixture.manager()
        defer { fixture.cleanup(manager) }
        let original = try fixture.seed("01 Intro")
        let audio = PlaybackAudioFixture.mp3()
        let file = fixture.music.appendingPathComponent("01 Intro.mp3")
        try audio.write(to: file)
        let other = PlaybackAudioFixture.mp3(seconds: 3)
        await manager.importSongs(from: [try fixture.source("01 Intro.mp3", data: other)], modelContext: fixture.context)

        #expect(manager.importSession?.issues.isEmpty == true)
        #expect(manager.importSession?.added.map(\.title) == ["01 Intro"])
        #expect(try Data(contentsOf: file) == audio)
        let first = try #require(try song("01 Intro", in: fixture))
        let second = try #require(try song("01 Intro 2", in: fixture))
        #expect(first.uuid == original.uuid && first.title == "Original title" && first.locations == ["gym", "legacy-tag"])
        #expect(second.uuid != first.uuid && second.title == "01 Intro")
        let url = try #require(AudioPlayerManager.url(for: second, in: fixture.music))
        #expect(try Data(contentsOf: url) == other)

        #expect(manager.deleteImportedSong(second, modelContext: fixture.context))
        #expect(try fixture.storedSongs().map(\.uuid) == [original.uuid])
        #expect(try Data(contentsOf: file) == audio)
    }

    @Test(arguments: [true, false])
    func theSameAudioUnderAnotherNameIsADuplicate(hashed: Bool) async throws {
        let fixture = try ImportFixture()
        let manager = fixture.manager()
        defer { fixture.cleanup(manager) }
        let original = try fixture.seed()
        let file = fixture.music.appendingPathComponent("track.mp3")
        try PlaybackAudioFixture.mp3().write(to: file)
        if hashed {
            original.contentHash = try await AudioFile.hash(of: file)
            try fixture.context.save()
        }
        await manager.importSongs(from: [try fixture.source("renamed.mp3")], modelContext: fixture.context)
        let issue = try #require(manager.importSession?.issues.first)
        #expect(issue.kind == .duplicate && issue.name == "Original title" && issue.songID == original.listeningID)
        #expect(try fixture.storedSongs().count == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.music.path) == ["track.mp3"])
    }

    @Test func replaceRefusesAFileThatHasChanged() async throws {
        let fixture = try ImportFixture()
        let manager = fixture.manager()
        defer { fixture.cleanup(manager) }
        _ = try fixture.seed()
        let audio = PlaybackAudioFixture.mp3()
        let file = fixture.music.appendingPathComponent("track.mp3")
        try audio.write(to: file)
        let source = try fixture.source("track.mp3")
        await manager.importSongs(from: [source], modelContext: fixture.context)
        let duplicate = try #require(manager.importSession?.issues.first)
        try PlaybackAudioFixture.mp3(seconds: 2).write(to: source)
        await manager.replaceDuplicate(duplicate, modelContext: fixture.context)
        #expect(manager.importSession?.issues.map(\.reason) == ["The file has changed"])
        #expect(try Data(contentsOf: file) == audio)
        #expect(try fixture.storedSongs().count == 1)
    }

    @Test func importingAMissingSongAgainBringsItBackWithItsContexts() async throws {
        let fixture = try ImportFixture()
        let manager = fixture.manager()
        defer { fixture.cleanup(manager) }
        let missing = try fixture.seed(title: "track", artist: "Unknown Artist")
        await manager.importSongs(from: [try fixture.source("track.mp3")], modelContext: fixture.context)
        let stored = try fixture.storedSongs()
        #expect(stored.map(\.uuid) == [missing.uuid])
        #expect(stored.first?.locations == ["gym", "legacy-tag"])
        #expect(stored.first?.contentHash != nil)
        #expect(FileManager.default.fileExists(atPath: fixture.music.appendingPathComponent("track.mp3").path))
    }

    @Test func aFileWithoutASongIsNeverOverwritten() async throws {
        let fixture = try ImportFixture()
        let manager = fixture.manager()
        defer { fixture.cleanup(manager) }
        let stray = fixture.music.appendingPathComponent("track.mp3")
        try Data("someone's audio".utf8).write(to: stray)
        await manager.importSongs(from: [try fixture.source("track.mp3")], modelContext: fixture.context)
        #expect(try Data(contentsOf: stray) == Data("someone's audio".utf8))
        #expect(try fixture.storedSongs().map(\.audioFileName) == ["track 2.mp3"])
    }

    @Test func otherAudioFilesKeepTheirExtensionAndPlay() async throws {
        let fixture = try ImportFixture()
        let manager = fixture.manager()
        defer { fixture.cleanup(manager) }
        let source = try fixture.source("Tone.WAV", data: PlaybackAudioFixture.wav())
        await manager.importSongs(from: [source], modelContext: fixture.context)
        let stored = try #require(try fixture.storedSongs().first)
        #expect(stored.audioFileName == "Tone.wav")
        #expect(manager.currentSong?.songName == "Tone")
        #expect(manager.songLength > 7.9)
        let duration = try #require(stored.duration)
        #expect(abs(duration - 8) < 0.1)
    }

    @Test func oldSongsAreReadOnceInTheBackground() async throws {
        let fixture = try ImportFixture()
        let manager = fixture.manager()
        defer { fixture.cleanup(manager) }
        _ = try fixture.seed("present")
        _ = try fixture.seed("gone")
        let file = fixture.music.appendingPathComponent("present.mp3")
        try PlaybackAudioFixture.mp3(seconds: 2).write(to: file)
        await LibraryBackfill.run(in: fixture.context, audio: manager)
        let present = try #require(try song("present", in: fixture))
        let hash = try await AudioFile.hash(of: file)
        #expect(present.contentHash == hash)
        #expect((present.duration ?? 0) > 1.9)
        #expect(present.title == "Original title" && present.locations == ["gym", "legacy-tag"])
        #expect(try song("gone", in: fixture)?.duration == nil)

        try PlaybackAudioFixture.mp3(seconds: 4).write(to: file)
        await LibraryBackfill.run(in: fixture.context, audio: manager)
        #expect(try song("present", in: fixture)?.contentHash == hash)
    }

    @Test func albumsPlayInTrackOrder() {
        let tracks: [(String, Int?)] = [("c", 10), ("a", nil), ("b", 2), ("d", 1)]
        let songs = tracks.map { title, track -> Song in
            let song = Song(title: title, songName: title, artist: nil, locations: [])
            song.trackNumber = track
            return song
        }
        #expect(songs.sorted(by: Song.inTrackOrder).map(\.title) == ["d", "b", "c", "a"])
    }

    @Test(arguments: [("3", 3), ("3/12", 3), (" 07 ", 7), ("0", nil), ("A1", nil), ("", nil)] as [(String, Int?)])
    func trackNumbersAreReadFromTags(text: String, number: Int?) {
        #expect(AudioFile.trackNumber(from: text) == number)
    }

    @Test func thumbnailsOutliveTheMemoryCacheUntilForgotten() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Artwork-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let audio = folder.appendingPathComponent("track.mp3")
        try Data("audio".utf8).write(to: audio)
        let covers = folder.appendingPathComponent("Covers", isDirectory: true)
        let small = try #require(ArtworkCache.Key(url: audio, pixels: 132))
        let large = try #require(ArtworkCache.Key(url: audio, pixels: 1_024))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
        }
        let cache = ArtworkCache(folder: covers)
        #expect(cache.entry(for: small) == nil)
        cache.store(image, for: small)
        cache.store(image, for: large)
        #expect(cache.entry(for: large)?.image != nil)
        let relaunched = ArtworkCache(folder: covers)
        #expect(relaunched.entry(for: small)?.image?.size.width == 10)
        #expect(relaunched.entry(for: large) == nil)
        relaunched.forget("track.mp3")
        #expect(relaunched.entry(for: small) == nil)
        relaunched.store(nil, for: small)
        let empty = try #require(ArtworkCache(folder: covers).entry(for: large))
        #expect(empty.image == nil)
    }
}
