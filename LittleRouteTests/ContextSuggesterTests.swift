import Foundation
import SwiftData
import Testing
@testable import LittleRoute

struct ContextSuggesterTests {
    private func contexts(_ genre: String?, tempo: Double? = nil, loudness: Double? = nil) -> [MusicContext] {
        ContextSuggester.contexts(for: SongTraits(genre: genre, tempo: tempo, loudness: loudness))
    }

    @Test func nothingIsSuggestedWithoutEvidence() {
        #expect(contexts(nil).isEmpty)
        #expect(contexts("Other").isEmpty)
        #expect(contexts("Comedy", tempo: 140, loudness: -5).isEmpty)
        #expect(contexts(nil, tempo: 100, loudness: -5).isEmpty)
        #expect(contexts(nil, loudness: -16).isEmpty)
    }

    @Test func onlyExtremesDecideWithoutAGenre() {
        #expect(contexts(nil, tempo: 150) == [.gym])
        #expect(contexts(nil, loudness: -8) == [.gym])
        #expect(contexts(nil, loudness: -30) == [.home])
        #expect(contexts(nil, tempo: 150, loudness: -30) == [.home])
    }

    @Test(arguments: [
        ("Drum & Bass", [.nightlife, .gym]), ("R&B", [.restaurant, .city]), ("Hip-Hop/Rap", [.gym, .city]),
        ("Trip-Hop", [.home, .work, .rainy]), ("Bossa Nova", [.restaurant, .beach]), ("Southern Rock", [.driving]),
        ("Heavy Metal", [.gym, .driving]), ("Alternative Rock", [.city, .driving])
    ] as [(String, [MusicContext])])
    func narrowGenresWinOverBroadOnes(genre: String, expected: [MusicContext]) {
        #expect(contexts(genre) == expected)
    }

    @Test func energyRefinesAGenre() {
        #expect(contexts("Rock") == [.driving])
        #expect(contexts("Rock", tempo: 140) == [.gym, .driving])
        #expect(contexts("Rock", loudness: -7) == [.gym, .driving])
        #expect(contexts("Techno", loudness: -30).isEmpty)
        #expect(contexts("Classical", tempo: 140) == [.home, .work])
    }

    @Test func noSongGetsMoreThanThreeOrAll() {
        for number in 0..<126 {
            let genre = AudioFile.genre(from: "\(number)")
            #expect(genre != nil)
            for loudness in [-30.0, -15, -5] {
                let found = contexts(genre, loudness: loudness)
                #expect(found.count <= 3 && Set(found).count == found.count && found.allSatisfy { ![.all, .street, .town].contains($0) })
            }
        }
    }

    @Test(arguments: [("17", "Rock"), ("(17)", "Rock"), ("(17)Rock", "Rock"), ("(4)Eurodisco", "Disco, Eurodisco"),
                      ("(51)(39)", "Techno-Industrial, Noise"), ("Rock\u{0}Folk", "Rock, Folk"), (" Dub ", "Dub"),
                      ("125", "Dance Hall"), ("300", nil), ("", nil)] as [(String, String?)])
    func genresAreReadFromTags(text: String, genre: String?) {
        #expect(AudioFile.genre(from: text) == genre)
    }

    @Test(arguments: [("128", 128), ("92.5", 92.5), ("92,5", 92.5), ("0", nil), ("999", nil), ("fast", nil)] as [(String, Double?)])
    func temposAreReadFromTags(text: String, tempo: Double?) {
        #expect(AudioFile.tempo(from: text) == tempo)
    }
}

@MainActor
@Suite(.serialized)
struct ContextSuggestionsTests {
    private func add(_ name: String, locations: [String] = ["all"], audio: Data, to fixture: ImportFixture) throws -> Song {
        let song = Song(title: name, songName: name, fileName: "\(name).wav", artist: nil, locations: locations, isImported: true)
        song.contentHash = name
        try audio.write(to: fixture.music.appendingPathComponent("\(name).wav"))
        fixture.context.insert(song)
        try fixture.context.save()
        return song
    }

    private func cache(_ fixture: ImportFixture) -> SongTraitsCache {
        SongTraitsCache(file: fixture.root.appendingPathComponent("traits.json"))
    }

    @Test func tagsAreReadFromAFile() async throws {
        let fixture = try ImportFixture()
        let manager = fixture.manager()
        defer { fixture.cleanup(manager) }
        var frames = Data()
        for (key, value) in [("TCON", "(18)"), ("TBPM", "132")] {
            frames.append(contentsOf: key.utf8)
            frames.append(contentsOf: [0, 0, 0, UInt8(value.utf8.count + 1), 0, 0, 0])
            frames.append(contentsOf: value.utf8)
        }
        let header = Data([73, 68, 51, 3, 0, 0, 0, 0, 0, UInt8(frames.count)])
        let tagged = try fixture.source("tagged.mp3", data: header + frames + PlaybackAudioFixture.mp3())
        let read = await SongTraits.read(at: tagged)
        let traits = try #require(read)
        #expect(traits.genre == "Techno")
        #expect(traits.tempo == 132)
        #expect(traits.loudness == nil)
    }

    @Test func loudnessIsMeasuredInDecibels() throws {
        let fixture = try ImportFixture()
        let manager = fixture.manager()
        defer { fixture.cleanup(manager) }
        let half = try fixture.source("half.wav", data: PlaybackAudioFixture.wav(sample: 16_384))
        let level = try #require(SongTraits.loudness(at: half))
        #expect(abs(level + 6.02) < 0.1)
        let silent = try fixture.source("silent.wav", data: PlaybackAudioFixture.wav())
        #expect(SongTraits.loudness(at: silent) == nil)
    }

    @Test func onlySongsWithNothingButAllAreOfferedAnything() async throws {
        let fixture = try ImportFixture()
        let manager = fixture.manager()
        defer { fixture.cleanup(manager) }
        let loud = try add("loud", audio: PlaybackAudioFixture.wav(sample: 16_384), to: fixture)
        let calm = try add("calm", audio: PlaybackAudioFixture.wav(sample: 1_000), to: fixture)
        let silent = try add("silent", audio: PlaybackAudioFixture.wav(), to: fixture)
        let sorted = try add("sorted", locations: ["all", "beach"], audio: PlaybackAudioFixture.wav(sample: 16_384), to: fixture)
        let songs = [loud, calm, silent, sorted]
        let suggestions = ContextSuggestions(cache: cache(fixture))
        await suggestions.find(for: songs, in: fixture.music)
        #expect(songs.map { suggestions.contexts(for: $0) } == [[.gym], [.home], [], []])
        #expect(songs.map(\.locations) == [["all"], ["all"], ["all"], ["all", "beach"]])

        try FileManager.default.removeItem(at: fixture.music.appendingPathComponent("loud.wav"))
        let later = ContextSuggestions(cache: cache(fixture))
        await later.find(for: songs, in: fixture.music)
        #expect(later.contexts(for: loud) == [.gym])
    }

    @Test func acceptingSavesOnceAndEachSongKeepsItsOwn() throws {
        let fixture = try ImportFixture()
        let manager = fixture.manager()
        defer { fixture.cleanup(manager) }
        let rock = try add("rock", audio: Data(), to: fixture)
        let jazz = try add("jazz", audio: Data(), to: fixture)
        let plain = try add("plain", audio: Data(), to: fixture)
        let songs = [rock, jazz, plain]
        let suggestions = ContextSuggestions(cache: cache(fixture))
        suggestions.offer([(rock, SongTraits(genre: "Rock")), (jazz, SongTraits(genre: "Jazz")), (plain, SongTraits())])
        var saves = 0
        let tagging = SongTagging(audio: manager) { saves += 1; try $0.save() }
        #expect(tagging.add(suggestions.additions(for: songs)))
        suggestions.settle(songs)
        #expect(saves == 1)
        #expect(songs.map(\.locations) == [["all", "driving"], ["all", "restaurant", "rainy"], ["all"]])
        #expect(suggestions.additions(for: songs).isEmpty)
    }

    @Test func aFailedAcceptChangesNothingAndCanBeTriedAgain() throws {
        let fixture = try ImportFixture()
        let manager = fixture.manager()
        defer { fixture.cleanup(manager) }
        let rock = try add("rock", audio: Data(), to: fixture)
        let suggestions = ContextSuggestions(cache: cache(fixture))
        suggestions.offer([(rock, SongTraits(genre: "Rock"))])
        let tagging = SongTagging(audio: manager) { _ in throw CocoaError(.fileWriteNoPermission) }
        #expect(!tagging.add(suggestions.additions(for: [rock])))
        #expect(rock.locations == ["all"])
        #expect(suggestions.contexts(for: rock) == [.driving])
    }

    @Test func aSettledSuggestionStaysAway() throws {
        let fixture = try ImportFixture()
        let manager = fixture.manager()
        defer { fixture.cleanup(manager) }
        let jazz = try add("jazz", audio: Data(), to: fixture)
        let suggestions = ContextSuggestions(cache: cache(fixture))
        suggestions.offer([(jazz, SongTraits(genre: "Jazz"))])
        suggestions.settle(.rainy, for: [jazz])
        #expect(suggestions.contexts(for: jazz) == [.restaurant])
        suggestions.settle([jazz])
        suggestions.offer([(jazz, SongTraits(genre: "Jazz"))])
        #expect(suggestions.contexts(for: jazz).isEmpty)
    }

    @Test func aCancelledReadingIsNotKept() async throws {
        let fixture = try ImportFixture()
        let manager = fixture.manager()
        defer { fixture.cleanup(manager) }
        let source = try fixture.source("loud.wav", data: PlaybackAudioFixture.wav(sample: 16_384))
        let task = Task { () -> SongTraits? in
            withUnsafeCurrentTask { $0?.cancel() }
            return await SongTraits.read(at: source)
        }
        let traits = await task.value
        #expect(traits == nil)
    }
}
