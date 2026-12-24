import Foundation
import Testing
@testable import LittleRoute

@MainActor
struct PlayQueueTests {
    private let history = ListeningHistory(store: nil)

    private func song(_ name: String, _ contexts: MusicContext...) -> Song {
        Song(title: name, songName: name, artist: nil, locations: contexts.map(\.storageKey), isImported: true)
    }

    private func queue(_ library: [Song], for context: MusicContext = .all) -> PlayQueue {
        var queue = PlayQueue()
        rebuild(&queue, library, for: context)
        return queue
    }

    private func rebuild(_ queue: inout PlayQueue, _ library: [Song], for context: MusicContext = .all,
                         playlistOrder: [String]? = nil, shuffle: Bool = false, automatic: Bool = false) {
        queue.rebuild(for: context, from: library, library: library, playlistOrder: playlistOrder, shuffle: shuffle,
                      automatic: automatic, history: history)
    }

    private func play(_ index: Int, in queue: inout PlayQueue) {
        let song = queue.songs[index]
        let isPicked = queue.takeTurn(song)
        queue.unload()
        queue.load(song, at: index)
        queue.finishTurn(song, isPicked: isPicked)
    }

    private func names(_ songs: [Song]) -> [String] { songs.map(\.songName) }

    // MARK: Choosing songs

    @Test func matchesComeFirstAndFillerFollowsOnlyAFew() {
        let few = [song("all", .all), song("beach", .beach), song("gym", .gym)]
        #expect(names(queue(few, for: .beach).songs) == ["beach", "all"])
        let many = few + (1...4).map { song("beach-\($0)", .beach) }
        #expect(names(queue(many, for: .beach).songs) == ["beach", "beach-1", "beach-2", "beach-3", "beach-4"])
    }

    @Test func aContextWithoutMatchesFallsBackToAll() {
        let queue = queue([song("all", .all), song("gym", .gym)], for: .beach)
        #expect(names(queue.songs) == ["all"])
        #expect(queue.context == .beach)
        #expect(queue.source == .all)
    }

    @Test func onlyAnAutomaticChangeKeepsThePreviousQueue() {
        let library = [song("a", .beach), song("b", .beach)]
        var queue = queue(library, for: .beach)
        play(0, in: &queue)
        rebuild(&queue, library, for: .gym, automatic: true)
        #expect(queue.isKeepingPrevious)
        #expect(names(queue.songs) == ["a", "b"])
        #expect(queue.source == .beach)
        rebuild(&queue, library, for: .park)
        #expect(!queue.isKeepingPrevious)
        #expect(queue.songs.isEmpty)
    }

    @Test func playlistOrderComesBeforeTitleOrder() {
        let library = [song("c", .all), song("a", .all), song("b", .all)]
        var queue = queue([])
        rebuild(&queue, library, playlistOrder: [library[2].listeningID])
        #expect(names(queue.songs) == ["b", "a", "c"])
    }

    @Test func aLoadedFillerSongIsLeftForANewContextsMatches() {
        let library = [song("all", .all), song("beach", .beach)]
        var queue = queue(library)
        play(0, in: &queue)
        rebuild(&queue, library, for: .beach, automatic: true)
        #expect(names(queue.songs) == ["beach", "all"])
        #expect(queue.currentIndex == nil)
        #expect(queue.ending == nil)
        #expect(queue.index(stepping: 1) == 0)
    }

    // MARK: Play next and shuffle

    @Test func aPickPlaysNextAndKeepsItsPlaceWhileLoaded() {
        let library = [song("a", .all), song("b", .all), song("gym", .gym)]
        var queue = queue(library)
        play(0, in: &queue)
        queue.playNext(library[2])
        #expect(names(queue.songs) == ["a", "gym", "b"])
        play(1, in: &queue)
        rebuild(&queue, library)
        #expect(names(queue.songs) == ["a", "gym", "b"])
        #expect(queue.currentIndex == 1)
        play(2, in: &queue)
        rebuild(&queue, library)
        #expect(names(queue.songs) == ["a", "b"])
    }

    @Test func shuffleStartsWithTheLoadedSongAndUndoesItself() {
        let library = (1...6).map { song("s\($0)", .all) }
        var queue = queue(library)
        play(3, in: &queue)
        queue.toggleShuffle(history: history)
        #expect(queue.isShuffled)
        #expect(queue.currentIndex == 0)
        #expect(Set(names(queue.songs)) == Set(names(library)))
        let shuffled = names(queue.songs)
        rebuild(&queue, library, shuffle: true)
        #expect(names(queue.songs) == shuffled)
        queue.toggleShuffle(history: history)
        #expect(names(queue.songs) == names(library))
        #expect(queue.currentIndex == 3)
    }

    // MARK: Moving through

    @Test func repeatDecidesWhatFollows() {
        var queue = queue([song("a", .all), song("b", .all)])
        play(1, in: &queue)
        #expect(queue.ending == .next(2, wraps: true))
        queue.cycleRepeatMode()
        #expect(queue.ending == .replay)
        queue.cycleRepeatMode()
        #expect(queue.ending == .stop)
        play(0, in: &queue)
        #expect(queue.ending == .next(1, wraps: false))
    }

    @Test func candidatesWrapAndSkipTheCurrentSong() {
        var queue = queue([song("a", .all), song("b", .all), song("c", .all)])
        play(1, in: &queue)
        #expect(queue.candidates(from: 2) == [2, 0, 1])
        #expect(queue.candidates(from: 0, step: -1, avoidingCurrent: true) == [0, 2])
        #expect(queue.candidates(from: 2, wraps: false) == [2])
        #expect(queue.index(stepping: -1) == 0)
    }
}
