import Foundation
import SwiftData
import Testing
@testable import LittleRoute

@MainActor
@Suite(.serialized)
struct SongTaggingTests {
    private struct SaveRefused: Error {}

    private let container: ModelContainer
    private let songs: [Song]
    private let audio = AudioPlayerManager(managesSystemAudio: false)

    init() throws {
        container = try ModelContainer(for: Song.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        songs = [["all"], ["all", "beach"], ["beach", "gym", "legacy-tag"]].enumerated().map { index, tags in
            Song(title: "Song \(index)", songName: "song-\(index)", artist: nil, locations: tags,
                 populationMin: nil, populationMax: nil, isImported: true)
        }
        songs.forEach(container.mainContext.insert)
        try container.mainContext.save()
    }

    private func stored() throws -> [[String]] {
        try ModelContext(container).fetch(FetchDescriptor<Song>(sortBy: [SortDescriptor(\.songName)])).map(\.locations)
    }

    @Test func coverageTellsOnFromSomeFromOff() {
        #expect(SongTagging.coverage(of: .beach, in: songs) == .some)
        #expect(SongTagging.coverage(of: .beach, in: Array(songs[1...])) == .all)
        #expect(SongTagging.coverage(of: .park, in: songs) == .none)
        #expect(SongTagging.coverage(of: .park, in: []) == .none)
    }

    @Test func aPartialContextGoesToEverySongAndRemovesNothing() throws {
        let tagging = SongTagging(audio: audio)
        tagging.toggle(.beach, for: songs)
        #expect(tagging.pendingRemoval == nil && tagging.saveError == nil)
        #expect(try stored() == [["all", "beach"], ["all", "beach"], ["beach", "gym", "legacy-tag"]])
    }

    @Test func aSharedContextComesOffEverySong() throws {
        let tagging = SongTagging(audio: audio)
        tagging.toggle(.beach, for: Array(songs[1...]))
        #expect(tagging.pendingRemoval == nil)
        #expect(try stored() == [["all"], ["all"], ["gym", "legacy-tag"]])
    }

    @Test func removingALastContextWaitsForAYes() throws {
        let tagging = SongTagging(audio: audio)
        tagging.toggle(.all, for: Array(songs[...1]))
        let removal = try #require(tagging.pendingRemoval)
        #expect(removal.context == .all && removal.songs.count == 2)
        #expect(try stored()[0] == ["all"])
        tagging.confirm(removal)
        #expect(tagging.pendingRemoval == nil)
        #expect(try stored() == [[], ["beach"], ["beach", "gym", "legacy-tag"]])
    }

    @Test func aFailedSaveRestoresEverySong() throws {
        let tagging = SongTagging(audio: audio) { _ in throw SaveRefused() }
        #expect(!tagging.add(.park, to: songs))
        #expect(tagging.saveError != nil)
        #expect(songs.map(\.locations) == [["all"], ["all", "beach"], ["beach", "gym", "legacy-tag"]])
    }

    @Test func addingTwiceChangesNothing() throws {
        let tagging = SongTagging(audio: audio)
        #expect(tagging.add(.gym, to: [songs[2]]))
        #expect(try stored()[2] == ["beach", "gym", "legacy-tag"])
    }
}
