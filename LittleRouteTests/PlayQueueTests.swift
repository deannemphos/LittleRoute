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

    // MARK: Editing

    @Test func upcomingWrapsUnlessRepeatIsOff() {
        let library = ["a", "b", "c", "d"].map { song($0, .all) }
        var queue = queue(library)
        #expect(names(queue.upcoming) == ["a", "b", "c", "d"])
        play(2, in: &queue)
        #expect(names(queue.upcoming) == ["d", "a", "b"])
        queue.cycleRepeatMode()
        #expect(names(queue.upcoming) == ["d", "a", "b"])
        queue.cycleRepeatMode()
        #expect(names(queue.upcoming) == ["d"])
        play(3, in: &queue)
        #expect(queue.upcoming.isEmpty)
    }

    @Test func movedSongsKeepTheirPlacesUntilANewContext() {
        let library = ["a", "b", "c", "d"].map { song($0, .all, .beach) }
        var queue = queue(library)
        play(1, in: &queue)
        queue.move(library[3].listeningID, after: nil)
        #expect(names(queue.songs) == ["a", "b", "d", "c"])
        queue.move(library[0].listeningID, after: library[3].listeningID)
        #expect(names(queue.upcoming) == ["d", "a", "c"])
        #expect(queue.currentIndex == 0)
        rebuild(&queue, library + [song("new", .all)])
        #expect(names(queue.songs) == ["b", "d", "a", "c", "new"])
        rebuild(&queue, library, for: .beach)
        #expect(names(queue.songs) == ["a", "b", "c", "d"])
    }

    @Test func aMoveInAShuffledQueueLeavesTheUnshuffledOrder() throws {
        let library = (1...6).map { song("s\($0)", .all) }
        var queue = queue(library)
        play(0, in: &queue)
        queue.toggleShuffle(history: history)
        let last = try #require(queue.upcoming.last)
        queue.move(last.listeningID, after: nil)
        #expect(queue.upcoming.first === last)
        let moved = names(queue.songs)
        rebuild(&queue, library, shuffle: true)
        #expect(names(queue.songs) == moved)
        queue.toggleShuffle(history: history)
        #expect(names(queue.songs) == names(library))
    }

    @Test func fillerCanBeMovedAheadOfMatchesEvenShuffled() {
        let library = [song("m1", .beach), song("m2", .beach), song("all", .all)]
        for shuffle in [false, true] {
            var queue = PlayQueue()
            rebuild(&queue, library, for: .beach, shuffle: shuffle)
            play(0, in: &queue)
            queue.move(library[2].listeningID, after: nil)
            rebuild(&queue, library, for: .beach, shuffle: shuffle)
            #expect(queue.upcoming.first?.songName == "all")
        }
    }

    @Test func removedSongsReturnOnlyInANewContext() {
        let library = ["a", "b", "c"].map { song($0, .all, .beach) }
        var queue = queue(library)
        play(0, in: &queue)
        queue.remove([library[0].listeningID, library[1].listeningID], current: library[0])
        #expect(names(queue.songs) == ["a", "c"])
        rebuild(&queue, library)
        #expect(names(queue.songs) == ["a", "c"])
        queue.toggleShuffle(history: history)
        queue.toggleShuffle(history: history)
        #expect(names(queue.songs) == ["a", "c"])
        rebuild(&queue, library, for: .beach)
        #expect(names(queue.songs) == ["a", "b", "c"])
    }

    @Test func removedSongsStayOutWhileThePreviousQueueIsKept() {
        let library = ["a", "b", "c"].map { song($0, .beach) }
        var queue = queue(library, for: .beach)
        play(0, in: &queue)
        queue.remove([library[1].listeningID], current: library[0])
        rebuild(&queue, library, for: .gym, automatic: true)
        #expect(queue.isKeepingPrevious)
        #expect(names(queue.songs) == ["a", "c"])
    }

    @Test func playNextBringsARemovedSongBack() {
        let library = ["a", "b", "c"].map { song($0, .all) }
        var queue = queue(library)
        play(0, in: &queue)
        queue.remove([library[2].listeningID], current: library[0])
        queue.playNext(library[2])
        #expect(names(queue.songs) == ["a", "c", "b"])
        rebuild(&queue, library)
        #expect(names(queue.songs) == ["a", "c", "b"])
    }

    @Test func aPickMovedDownStaysInThisContextOnly() {
        let library = [song("a", .all), song("b", .all), song("c", .all), song("gym", .gym), song("beach", .beach)]
        var queue = queue(library)
        play(0, in: &queue)
        queue.playNext(library[3])
        queue.move(library[3].listeningID, after: library[1].listeningID)
        #expect(names(queue.songs) == ["a", "b", "gym", "c"])
        rebuild(&queue, library)
        #expect(names(queue.songs) == ["a", "b", "gym", "c"])
        rebuild(&queue, library, for: .beach, automatic: true)
        #expect(names(queue.songs) == ["beach", "a", "b", "c"])
    }

    @Test func aSongMovedBetweenPicksPlaysBetweenThem() {
        let library = ["a", "b", "c", "x", "y"].map { song($0, .all) }
        var queue = queue(library)
        play(0, in: &queue)
        queue.playNext(library[4])
        queue.playNext(library[3])
        #expect(names(queue.songs) == ["a", "x", "y", "b", "c"])
        queue.move(library[2].listeningID, after: library[3].listeningID)
        for name in ["x", "c", "y", "b"] {
            play(queue.index(stepping: 1), in: &queue)
            #expect(queue.songs[queue.currentIndex ?? 0].songName == name)
            rebuild(&queue, library)
        }
    }

    @Test func clearingLeavesOnlyTheLoadedSongEvenOutsideTheQueue() {
        let library = [song("beach", .beach), song("gym", .gym)]
        var queue = queue(library, for: .beach)
        play(0, in: &queue)
        rebuild(&queue, library, for: .gym, automatic: true)
        #expect(names(queue.songs) == ["gym"])
        #expect(queue.currentIndex == nil)
        queue.remove(Set(queue.upcoming.map(\.listeningID)), current: library[0])
        #expect(names(queue.songs) == ["beach"])
        #expect(queue.currentIndex == 0)
        rebuild(&queue, library, for: .gym)
        #expect(names(queue.songs) == ["beach"])
    }

    @Test func aClearedQueueRefillsWhenItsLastSongGoes() {
        let library = ["a", "b", "c"].map { song($0, .all) }
        var queue = queue(library)
        play(0, in: &queue)
        queue.remove(Set(queue.upcoming.map(\.listeningID)), current: library[0])
        #expect(names(queue.songs) == ["a"])
        rebuild(&queue, Array(library.dropFirst()))
        #expect(names(queue.songs) == ["b", "c"])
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
