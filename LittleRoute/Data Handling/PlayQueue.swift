import Foundation

/// The order songs play in. It never touches the player: `loadedID` says which song the player has,
/// and that song can be outside the queue while it finishes.
struct PlayQueue {
    enum RepeatMode { case all, one, off }
    enum Ending: Equatable { case replay, stop, next(Int, wraps: Bool) }

    private(set) var songs: [Song] = []
    private(set) var context = MusicContext.all
    private(set) var source = MusicContext.all
    private(set) var isShuffled = false
    private(set) var isLibrary = false
    private(set) var isKeepingPrevious = false
    private(set) var repeatMode = RepeatMode.all
    private(set) var currentIndex: Int?
    private(set) var loadedID: String?
    /// The queue before shuffling and without songs from Play next.
    private(set) var ordered: [Song] = []

    /// Songs tagged All that follow a context's few matches.
    private var filler: Set<String> = []
    /// Songs chosen with Play next, waiting for their turn.
    private var upNext: [Song] = []
    /// The loaded song, if Play next chose it. It keeps its place when the queue is rebuilt.
    private var picked: Song?
    private var lastUnpicked: String?
    /// The loaded song is only filler in a new context, so the matches play next.
    private var isLeavingFiller = false
    private static let fewMatches = 1..<5

    // Changes made by hand. They last until the queue is built from something else.
    private var removed: Set<String> = []
    private var isArranged = false
    private var isShuffleArranged = false
    /// Songs from Play next that were moved further down, which the context itself may not include.
    private var guests: [Song] = []

    // MARK: Building

    /// `songs` are the ones to choose from. `playlistOrder` is nil when they are already in playing order.
    /// An `automatic` change with nothing to play keeps the previous queue.
    mutating func rebuild(for newContext: MusicContext, from songs: [Song], library: [Song], playlistOrder: [String]?,
                          shuffle: Bool, automatic: Bool = false, hasPlayed: Bool = false, history: ListeningHistory) {
        let wasLibrary = isLibrary
        if automatic || songs.isEmpty || newContext != context { isLibrary = false }
        let isNewSource = newContext != context || wasLibrary != isLibrary
        refreshPicks(from: library)
        if isLibrary {
            fill(with: Self.sorted(songs, by: playlistOrder), shuffle: shuffle, history: history)
            return
        }
        var matches = songs.filter { $0.isTagged(newContext) }
        var newSource = newContext
        if matches.isEmpty && newContext != .all {
            newSource = .all
            matches = songs.filter { $0.isTagged(.all) }
        }
        var others: [Song] = []
        if newSource != .all, Self.fewMatches.contains(matches.count) {
            others = songs.filter { $0.isTagged(.all) && !$0.isTagged(newSource) }
        }
        let canKeep = automatic || (isKeepingPrevious && newContext == context)
        isKeepingPrevious = false
        if matches.isEmpty, canKeep, !songs.isEmpty, loadedID != nil {
            let fresh = Self.byID(songs)
            let kept = ordered.compactMap { fresh[$0.listeningID] }
            if !kept.isEmpty || picked != nil {
                matches = kept.filter { !filler.contains($0.listeningID) }
                others = kept.filter { filler.contains($0.listeningID) }
                newSource = matches.isEmpty && !others.isEmpty ? .all : source
                isKeepingPrevious = true
            }
        }
        context = newContext
        source = newSource
        let isLeaving = isNewSource && !isKeepingPrevious
        if isLeaving && hasPlayed { picked = nil }
        if isLeaving { forgetEdits() }
        let order = isKeepingPrevious ? nil : playlistOrder
        fill(with: Self.sorted(matches, by: order), filler: Self.sorted(others, by: order), shuffle: shuffle,
             leavingFiller: (isLeaving || isLeavingFiller) && picked == nil, history: history)
    }

    mutating func useLibrary(_ songs: [Song], playlistOrder: [String]?, history: ListeningHistory) {
        isKeepingPrevious = false
        isLibrary = true
        source = .all
        forgetEdits()
        fill(with: Self.sorted(songs, by: playlistOrder), shuffle: isShuffled, history: history)
    }

    /// Call before rebuilding from a playlist or library that someone chose.
    mutating func startOver() {
        isLibrary = false
        forgetEdits()
    }

    mutating func toggleShuffle(history: ListeningHistory) {
        isShuffled.toggle()
        isShuffleArranged = false
        songs = arranged(isShuffled ? shuffled(history) : ordered, pickedFirst: isShuffled)
        currentIndex = loadedIndex(in: songs)
    }

    mutating func cycleRepeatMode() {
        switch repeatMode {
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        case .off: repeatMode = .all
        }
    }

    mutating func playNext(_ song: Song) {
        upNext.removeAll { $0.listeningID == song.listeningID }
        upNext.insert(song, at: 0)
        removed.remove(song.listeningID)
        placeUpNext()
    }

    // MARK: Editing

    /// What plays after the loaded song. With repeat off, the songs before it are over.
    var upcoming: [Song] {
        let current = min(currentIndex ?? 0, songs.count)
        let later = songs[current...]
        let earlier = repeatMode == .off ? [] : songs[..<current]
        return (later + earlier).filter { $0.listeningID != loadedID }
    }

    /// Moves an upcoming song to just after another, or to the front for nil.
    mutating func move(_ id: String, after previousID: String?) {
        guard id != previousID, let song = upcoming.first(where: { $0.listeningID == id }) else { return }
        songs.removeAll { $0.listeningID == id }
        let previous = previousID.flatMap { previousID in songs.firstIndex { $0.listeningID == previousID } }
        songs.insert(song, at: (previous ?? loadedIndex(in: songs)).map { $0 + 1 } ?? 0)
        currentIndex = loadedIndex(in: songs)
        updateUpNext(moving: song)
        if isShuffled {
            isShuffleArranged = true
            ordered += guests.filter { guest in !ordered.contains { $0.listeningID == guest.listeningID } }
        } else {
            isArranged = true
            orderBySongs()
        }
        rememberPlace()
    }

    /// Takes songs out until the queue is built from something else. The loaded song stays, and becomes
    /// the queue when nothing else is left.
    mutating func remove(_ ids: Set<String>, current: Song?) {
        let ids = ids.filter { $0 != loadedID }
        removed.formUnion(ids)
        songs.removeAll { ids.contains($0.listeningID) }
        ordered.removeAll { ids.contains($0.listeningID) }
        upNext.removeAll { ids.contains($0.listeningID) }
        guests.removeAll { ids.contains($0.listeningID) }
        currentIndex = loadedIndex(in: songs)
        rememberPlace()
        guard currentIndex == nil, upcoming.isEmpty, let current, current.listeningID == loadedID else { return }
        isLeavingFiller = false
        picked = current
        songs = [current]
        currentIndex = 0
    }

    mutating func forgetEdits() {
        removed = []
        guests = []
        isArranged = false
        isShuffleArranged = false
    }

    /// A song moved in among the ones from Play next joins them, and one moved below another song leaves them.
    private mutating func updateUpNext(moving song: Song) {
        guard !upNext.isEmpty else { return }
        var waiting = Set(upNext.map(\.listeningID))
        let coming = upcoming
        let place = coming.firstIndex { $0.listeningID == song.listeningID } ?? 0
        if waiting.contains(song.listeningID) {
            if coming[..<place].contains(where: { !waiting.contains($0.listeningID) }) {
                waiting.remove(song.listeningID)
                guests.append(song)
            }
        } else if coming[place...].contains(where: { waiting.contains($0.listeningID) }) {
            waiting.insert(song.listeningID)
        }
        upNext = coming.filter { waiting.contains($0.listeningID) }
    }

    /// Takes the order of `songs`. Songs that wait in Play next keep their usual places.
    private mutating func orderBySongs() {
        let waiting = Set(upNext.map(\.listeningID))
        let members = Set((ordered + guests).map(\.listeningID)).subtracting(waiting)
        var arranged = songs.filter { members.contains($0.listeningID) }[...]
        ordered = ordered.map { song in
            if waiting.contains(song.listeningID) { return song }
            return arranged.popFirst() ?? song
        }
        ordered.append(contentsOf: arranged)
    }

    private mutating func rememberPlace() {
        guard picked != nil, let currentIndex else { return }
        let members = Set(ordered.map(\.listeningID))
        lastUnpicked = songs[..<currentIndex].last { members.contains($0.listeningID) }?.listeningID
    }

    // MARK: Following the player

    /// Whether Play next chose the song, which stops waiting for its turn.
    mutating func takeTurn(_ song: Song) -> Bool {
        let id = song.listeningID
        let isPicked = upNext.contains { $0.listeningID == id } || picked?.listeningID == id
        upNext.removeAll { $0.listeningID == id }
        return isPicked
    }

    mutating func load(_ song: Song, at index: Int?) {
        loadedID = song.listeningID
        currentIndex = index
    }

    mutating func finishTurn(_ song: Song, isPicked: Bool) {
        if isPicked { picked = song } else { lastUnpicked = song.listeningID }
        if !upNext.isEmpty { placeUpNext() }
    }

    mutating func unload(at index: Int? = nil) {
        loadedID = nil
        picked = nil
        isLeavingFiller = false
        currentIndex = index
    }

    // MARK: Moving through

    /// The position one step away, wrapping at the ends. The queue must not be empty.
    func index(stepping step: Int) -> Int {
        currentIndex.map { ($0 + step + songs.count) % songs.count } ?? 0
    }

    /// Positions to try in turn, because a song's file can be missing.
    func candidates(from index: Int, step: Int = 1, avoidingCurrent: Bool = false, wraps: Bool = true) -> [Int] {
        let count = songs.count
        let excluded = avoidingCurrent && count > 1 && loadedID != nil ? currentIndex : nil
        return (0..<count).map { index + $0 * step }
            .filter { wraps || $0 < count }
            .map { ($0 + count) % count }
            .filter { $0 != excluded }
    }

    /// What follows when the loaded song ends. Nil when it is outside the queue.
    var ending: Ending? {
        guard let currentIndex else { return nil }
        switch repeatMode {
        case .one: return .replay
        case .all: return .next(currentIndex + 1, wraps: true)
        case .off: return currentIndex + 1 == songs.count ? .stop : .next(currentIndex + 1, wraps: false)
        }
    }

    // MARK: Rules

    private static func byID(_ songs: [Song]) -> [String: Song] {
        Dictionary(songs.map { ($0.listeningID, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Playlist songs first, in its order, then the rest by title.
    private static func sorted(_ songs: [Song], by playlistOrder: [String]?) -> [Song] {
        guard let playlistOrder else { return songs }
        let places = Dictionary(playlistOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return songs.sorted {
            let (left, right) = (places[$0.listeningID] ?? .max, places[$1.listeningID] ?? .max)
            if left != right { return left < right }
            let comparison = $0.title.localizedStandardCompare($1.title)
            return comparison == .orderedSame ? $0.songName < $1.songName : comparison == .orderedAscending
        }
    }

    private mutating func refreshPicks(from library: [Song]) {
        guard !upNext.isEmpty || picked != nil || !guests.isEmpty else { return }
        let fresh = Self.byID(library)
        upNext = upNext.compactMap { fresh[$0.listeningID] }
        picked = picked.flatMap { fresh[$0.listeningID] }
        guests = guests.compactMap { fresh[$0.listeningID] }
    }

    private mutating func fill(with allMatches: [Song], filler allOthers: [Song] = [], shuffle: Bool,
                               leavingFiller: Bool = false, history: ListeningHistory) {
        // When the rest was removed and the last song has gone too, start again.
        let all = allMatches + allOthers
        if !all.isEmpty, picked == nil, upNext.isEmpty, guests.isEmpty,
           all.allSatisfy({ removed.contains($0.listeningID) }) { removed = [] }
        let others = allOthers.filter { !removed.contains($0.listeningID) }
        var matches = allMatches.filter { !removed.contains($0.listeningID) }
        if !guests.isEmpty {
            let members = Set((matches + others).map(\.listeningID))
            matches += guests.filter { !members.contains($0.listeningID) }
        }
        ordered = isArranged ? keepingPlaces(of: ordered, matches + others) : matches + others
        filler = Set(others.map(\.listeningID))
        isLeavingFiller = leavingFiller && loadedID.map(filler.contains) == true
        if shuffle && isShuffled {
            songs = arranged(isShuffleArranged ? reshuffled(matches + others, history)
                             : reshuffled(matches, history) + reshuffled(others, history))
        } else {
            isShuffleArranged = false
            songs = arranged(shuffle ? shuffled(history) : ordered, pickedFirst: shuffle)
        }
        isShuffled = shuffle
        currentIndex = loadedIndex(in: songs)
    }

    private func keepingPlaces(of old: [Song], _ songs: [Song]) -> [Song] {
        var fresh = Self.byID(songs)
        let survivors = old.compactMap { fresh.removeValue(forKey: $0.listeningID) }
        return survivors + songs.filter { fresh[$0.listeningID] != nil }
    }

    /// Songs already in the queue keep their shuffled places; new ones follow.
    private func reshuffled(_ songs: [Song], _ history: ListeningHistory) -> [Song] {
        var fresh = Self.byID(songs)
        let survivors = self.songs.compactMap { fresh.removeValue(forKey: $0.listeningID) }
        return survivors + history.shuffled(Array(fresh.values), id: \.listeningID)
    }

    private func shuffled(_ history: ListeningHistory) -> [Song] {
        let matches = ordered.filter { !filler.contains($0.listeningID) }
        let others = ordered.filter { filler.contains($0.listeningID) }
        return history.shuffled(matches, current: loadedID, id: \.listeningID)
            + history.shuffled(others, current: loadedID, id: \.listeningID)
    }

    /// A rebuilt queue, with a loaded pick after the last song that was not one.
    private func arranged(_ songs: [Song], pickedFirst: Bool = false) -> [Song] {
        guard let picked else { return placingUpNext(in: songs) }
        var queue = songs.filter { $0.listeningID != picked.listeningID }
        let previous = pickedFirst ? nil : queue.firstIndex { $0.listeningID == lastUnpicked }
        queue.insert(picked, at: previous.map { $0 + 1 } ?? 0)
        return placingUpNext(in: queue)
    }

    private func placingUpNext(in songs: [Song]) -> [Song] {
        guard !upNext.isEmpty else { return songs }
        let waiting = Set(upNext.map(\.listeningID))
        var queue = songs.filter { !waiting.contains($0.listeningID) }
        queue.insert(contentsOf: upNext, at: loadedIndex(in: queue).map { $0 + 1 } ?? 0)
        return queue
    }

    private mutating func placeUpNext() {
        songs = placingUpNext(in: songs)
        currentIndex = loadedIndex(in: songs)
    }

    private func loadedIndex(in songs: [Song]) -> Int? {
        guard !isLeavingFiller, let loadedID else { return nil }
        return songs.firstIndex { $0.listeningID == loadedID }
    }
}
