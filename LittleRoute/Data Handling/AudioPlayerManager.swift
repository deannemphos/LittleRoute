import Foundation
import AVFoundation
import MediaPlayer
import Observation
import SwiftData
import UIKit
import os

@MainActor
@Observable
class AudioPlayerManager: NSObject, AVAudioPlayerDelegate {
    var isPaused = true
    var songLength: TimeInterval = 0
    var currentTime: TimeInterval = 0
    var currentSong: Song?
    private var queue = PlayQueue()
    private(set) var hasLibrarySongs = false
    private(set) var sleepTimerEnd: Date?
    public private(set) var playbackError: String?
    var history: ListeningHistory
    var playlists: PlaylistStore

    @ObservationIgnored private(set) var artwork: MPMediaItemArtwork?
    @ObservationIgnored private var artworkTask: Task<Void, Never>?
    @ObservationIgnored private let artworkLoader: ArtworkLoader?
    @ObservationIgnored private var recordedPlay = false
    @ObservationIgnored private var retainedModelContexts: [ObjectIdentifier: ModelContext] = [:]
    @ObservationIgnored private var playingModelContext: ModelContext?
    @ObservationIgnored private var audioPlayer: (any SongPlayer)?
    @ObservationIgnored private var playbackTimer: Timer?
    @ObservationIgnored private var progressVisible = true
    @ObservationIgnored private var sleepTask: Task<Void, Never>?
    @ObservationIgnored private let positionStore: UserDefaults?
    @ObservationIgnored private var triedRestore = false
    @ObservationIgnored private var restoredPosition = false
    @ObservationIgnored private var transitionTask: Task<Void, Never>?
    @ObservationIgnored private var fadingOutPlayerID: ObjectIdentifier?
    @ObservationIgnored private var generation: UInt = 0
    @ObservationIgnored private var wasPlayingBeforeInterruption = false
    @ObservationIgnored private var hasActivatedSession = false
    @ObservationIgnored let importer: LibraryImporter
    @ObservationIgnored private let playerFactory: ((Song) throws -> AVAudioPlayer)?
    @ObservationIgnored private let managesSystemAudio: Bool

    typealias ArtworkLoader = @Sendable (_ songName: String, _ url: URL?) async -> UIImage?

    static let shared = AudioPlayerManager(positionStore: .standard)
    nonisolated static let positionKey = "savedPosition"

    // Tests can supply their own players.
    init(playerFactory: ((Song) throws -> AVAudioPlayer)? = nil,
         musicDirectory: URL = AudioPlayerManager.importedMusicDirectory,
         managesSystemAudio: Bool = true,
         positionStore: UserDefaults? = nil,
         artworkLoader: ArtworkLoader? = nil,
         saveChanges: @escaping (ModelContext) throws -> Void = { try $0.save() }) {
        self.playerFactory = playerFactory
        self.importer = LibraryImporter(musicDirectory: musicDirectory, saveChanges: saveChanges)
        self.managesSystemAudio = managesSystemAudio
        self.positionStore = positionStore
        let systemLoader: ArtworkLoader = { await CoverArt.nowPlaying(songName: $0, url: $1) }
        self.artworkLoader = artworkLoader ?? (managesSystemAudio ? systemLoader : nil)
        self.history = ListeningHistory(store: positionStore)
        self.playlists = PlaylistStore(store: positionStore)
        super.init()
        importer.audio = self
        if managesSystemAudio {
            configureAudioSession()
            observeAudioSessionEvents()
            setupRemoteCommands()
        }
    }

    deinit {
        transitionTask?.cancel()
        sleepTask?.cancel()
        artworkTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    public func reportPlaybackError(_ message: String) {
        playbackError = message
    }

    public func clearPlaybackError() {
        playbackError = nil
    }

    var songQueue: [Song] { queue.songs }
    /// What plays after the current song.
    var upcomingSongs: [Song] { queue.upcoming }
    var currentContext: MusicContext { queue.context }
    var queueSource: MusicContext { queue.source }
    var isShuffled: Bool { queue.isShuffled }
    var isLibraryQueue: Bool { queue.isLibrary }
    var isKeepingPreviousQueue: Bool { queue.isKeepingPrevious }
    var repeatMode: PlayQueue.RepeatMode { queue.repeatMode }

    var progress: Double {
        guard songLength > 0 else { return 0 }
        return min(1, max(0, currentTime / songLength))
    }

    private func configureAudioSession() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        } catch {
            playbackError = "Audio setup failed. Try playing again: \(error.localizedDescription)"
            Log.playback.error("Audio setup failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func activateSession() -> Bool {
        guard managesSystemAudio else { return true }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            hasActivatedSession = true
            return true
        } catch {
            playbackError = "Cannot start audio. Try again: \(error.localizedDescription)"
            return false
        }
    }

    private func deactivateSession() {
        guard hasActivatedSession else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            hasActivatedSession = false
        } catch {
            playbackError = "Could not release the audio session: \(error.localizedDescription)"
        }
    }

    private func observeAudioSessionEvents() {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        center.addObserver(self, selector: #selector(handleInterruption(_:)),
                           name: AVAudioSession.interruptionNotification, object: session)
        center.addObserver(self, selector: #selector(handleRouteChange(_:)),
                           name: AVAudioSession.routeChangeNotification, object: session)
        center.addObserver(self, selector: #selector(mediaServicesReset(_:)),
                           name: AVAudioSession.mediaServicesWereResetNotification, object: session)
        center.addObserver(self, selector: #selector(backgrounded(_:)),
                           name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(foregrounded(_:)),
                           name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    @objc private func backgrounded(_ notification: Notification) {
        stopPlaybackTimer()
        savePosition()
    }

    @objc private func foregrounded(_ notification: Notification) {
        startPlaybackTimer()
    }

    func setProgressVisible(_ visible: Bool) {
        progressVisible = visible
        startPlaybackTimer()
    }

    @objc nonisolated private func handleInterruption(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        let options = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
        let shouldResume = AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            switch type {
            case .began:
                self.interruptionBegan()
            case .ended:
                self.interruptionEnded(shouldResume: shouldResume)
            @unknown default:
                break
            }
        }
    }

    func interruptionBegan() {
        let wasPlaying = !isPaused && audioPlayer != nil
        cancelTransition()
        wasPlayingBeforeInterruption = wasPlaying
        pauseLoadedSong()
    }

    func interruptionEnded(shouldResume: Bool) {
        guard wasPlayingBeforeInterruption else { return }
        wasPlayingBeforeInterruption = false
        guard shouldResume, isPaused else { return }
        resume()
    }

    @objc nonisolated private func handleRouteChange(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
        DispatchQueue.main.async { [weak self] in
            self?.cancelTransition()
            self?.pauseLoadedSong()
        }
    }

    @objc nonisolated private func mediaServicesReset(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in self?.recoverFromMediaServicesReset() }
    }

    /// Every audio object is dead after a reset, so the current song gets a new player, paused.
    func recoverFromMediaServicesReset() {
        let song = currentSong
        let modelContext = playingModelContext
        let time = audioPlayer?.currentTime ?? 0
        let (savedQueue, recorded) = (queue, recordedPlay)
        cancelTransition()
        clearPlayer()
        if managesSystemAudio {
            AudioGraph.shared.discard()
            hasActivatedSession = false
            configureAudioSession()
        }
        guard let song, withExtendedLifetime(modelContext, { prepare(song, at: savedQueue.currentIndex) }) else { return }
        queue = savedQueue
        recordedPlay = recorded
        seek(to: time)
    }

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isPaused else { return }
                self.musicPlayPause()
            }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.cancelTransition()
                self.pauseLoadedSong()
            }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.musicPlayPause() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.skip() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent,
                  event.positionTime.isFinite else { return .commandFailed }
            let position = event.positionTime
            Task { @MainActor [weak self] in self?.seek(to: position) }
            return .success
        }
    }

    private func updateNowPlayingInfo() {
        guard managesSystemAudio else { return }
        guard let currentSong, let audioPlayer else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: currentSong.title,
            MPMediaItemPropertyArtist: currentSong.artist ?? "Unknown Artist",
            MPMediaItemPropertyPlaybackDuration: songLength,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: audioPlayer.currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPaused ? 0.0 : 1.0
        ]
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func loadArtwork(for song: Song) {
        guard let artworkLoader else { return }
        let name = song.songName
        let url = Self.url(for: song, in: musicDirectory)
        artworkTask = Task { [weak self] in
            let image = await artworkLoader(name, url)
            guard let self, !Task.isCancelled, let image else { return }
            self.artwork = CoverArt.mediaArtwork(image)
            self.updateNowPlayingInfo()
        }
    }

    private func cancelTransition() {
        generation &+= 1
        transitionTask?.cancel()
        transitionTask = nil
        fadingOutPlayerID = nil
        audioPlayer?.setVolume(1, fadeDuration: 0)
        wasPlayingBeforeInterruption = false
    }

    /// The active playlist's songs, or the whole library without one.
    func playable(_ library: [Song]) -> [Song] {
        guard let playlist = playlists.active else { return library }
        let members = playlist.members(of: library)
        return members.isEmpty ? library : members
    }

    func editPlaylists(songs library: [Song], _ edit: (inout PlaylistStore) -> Void) {
        let previous = playlists.active
        edit(&playlists)
        guard playlists.active?.songIDs ?? [] != previous?.songIDs ?? [] else { return }
        if playlists.active?.id != previous?.id { queue.forgetEdits() }
        reloadQueue(songs: library)
    }

    /// SwiftData results are unordered, so they get an order; songs outside a store keep theirs.
    private func playlistOrder(for songs: [Song]) -> [String]? {
        guard songs.first?.modelContext != nil else { return nil }
        return playlists.active?.songIDs ?? []
    }

    private func resolveQueue(context: MusicContext, shuffle: Bool, songs library: [Song],
                              automatic: Bool = false) {
        let songs = playable(library)
        hasLibrarySongs = !library.isEmpty
        queue.rebuild(for: context, from: songs, library: library, playlistOrder: playlistOrder(for: songs),
                      shuffle: shuffle, automatic: automatic, hasPlayed: recordedPlay, history: history)
        retainModelContexts()
    }

    private func useLibraryQueue(_ songs: [Song]) {
        hasLibrarySongs = true
        queue.useLibrary(songs, playlistOrder: playlistOrder(for: songs), history: history)
        retainModelContexts()
    }

    private func retainModelContexts() {
        var contexts: [ObjectIdentifier: ModelContext] = [:]
        for song in queue.songs {
            if let context = song.modelContext {
                contexts[ObjectIdentifier(context)] = context
            }
        }
        retainedModelContexts = contexts
    }

    public func reloadQueue(newContext: MusicContext, shuffle: Bool, songs: [Song],
                            keepCurrentSong: Bool = true) {
        let wasPlaying = !isPaused
        cancelTransition()
        resolveQueue(context: newContext, shuffle: shuffle, songs: songs)
        if !triedRestore {
            triedRestore = true
            if keepCurrentSong, !wasPlaying, restorePosition(from: songs) { return }
        }
        settleQueue(keepCurrentSong: keepCurrentSong, autoplay: wasPlaying)
    }

    func reloadQueue(songs: [Song]) {
        reloadQueue(newContext: currentContext, shuffle: isShuffled, songs: songs)
    }

    /// `reinstalled` holds the `listeningID`s of songs with new audio.
    func libraryChanged(to songs: [Song], reinstalled: Set<String>) {
        let reloadCurrentSong = queue.loadedID.map(reinstalled.contains) ?? false
        let wasPlaying = !isPaused
        cancelTransition()
        resolveQueue(context: currentContext, shuffle: isShuffled, songs: songs)
        // The current song's file was replaced, so it needs a new player.
        settleQueue(keepCurrentSong: true, autoplay: wasPlaying, reloadCurrentSong: reloadCurrentSong)
    }

    private func settleQueue(keepCurrentSong: Bool, autoplay: Bool, reloadCurrentSong: Bool = false) {
        guard !queue.songs.isEmpty else {
            clearPlayer()
            playbackError = nil
            deactivateSession()
            return
        }
        if keepCurrentSong, let index = queue.currentIndex, audioPlayer != nil {
            if reloadCurrentSong {
                if loadSong(at: index), autoplay { playLoadedSong() }
                return
            }
            currentSong = queue.songs[index]
            playingModelContext = currentSong?.modelContext
            if autoplay && isPaused { playLoadedSong() }
            updateNowPlayingInfo()
            return
        }
        if loadSong(at: 0), autoplay { playLoadedSong() }
    }

    // Fades out, then in, so two songs never overlap. Reloading the queue cancels a pending switch.
    public func switchContext(to newContext: MusicContext, songs: [Song],
                              fadeDuration: TimeInterval = 1.5, finishCurrent: Bool = false) {
        let wasPlaying = !isPaused
        cancelTransition()
        resolveQueue(context: newContext, shuffle: isShuffled, songs: songs, automatic: true)
        if queue.currentIndex != nil {
            settleQueue(keepCurrentSong: true, autoplay: wasPlaying)
            return
        }
        guard wasPlaying, let player = audioPlayer, !queue.songs.isEmpty else {
            settleQueue(keepCurrentSong: true, autoplay: wasPlaying)
            return
        }
        if finishCurrent { return }
        let duration = fadeDuration.isFinite ? min(30, max(0, fadeDuration)) : 0
        let token = generation
        let playerID = ObjectIdentifier(player)
        fadingOutPlayerID = playerID
        player.setVolume(0, fadeDuration: duration)
        transitionTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(duration)) } catch { return }
            guard let self, !Task.isCancelled, self.generation == token,
                  let oldPlayer = self.audioPlayer, ObjectIdentifier(oldPlayer) == playerID,
                  !self.isPaused else { return }
            self.fadingOutPlayerID = nil
            guard self.loadSong(at: 0) else {
                self.transitionTask = nil
                return
            }
            self.audioPlayer?.volume = 0
            guard self.playLoadedSong(), let nextPlayer = self.audioPlayer else {
                self.audioPlayer?.volume = 1
                self.transitionTask = nil
                return
            }
            let nextID = ObjectIdentifier(nextPlayer)
            nextPlayer.setVolume(1, fadeDuration: duration)
            do { try await Task.sleep(for: .seconds(duration)) } catch { return }
            guard !Task.isCancelled, self.generation == token,
                  let current = self.audioPlayer, ObjectIdentifier(current) == nextID else { return }
            current.volume = 1
            self.transitionTask = nil
        }
    }

    public func startPlaybackIfNothingElseIsPlaying() {
        guard !restoredPosition, currentSong != nil, isPaused else { return }
        guard !managesSystemAudio || !AVAudioSession.sharedInstance().isOtherAudioPlaying else { return }
        musicPlayPause()
    }

    public func musicPlayPause() {
        cancelTransition()
        if isPaused { resume() } else { pauseLoadedSong() }
    }

    // A loaded song may be outside the queue while it finishes; the next one then comes from the top.
    private func resume() {
        if audioPlayer == nil {
            guard !queue.songs.isEmpty, loadSong(at: queue.currentIndex ?? 0) else { return }
        }
        playLoadedSong()
    }

    private func pauseLoadedSong() {
        audioPlayer?.pause()
        currentTime = audioPlayer?.currentTime ?? 0
        isPaused = true
        savePosition()
        stopPlaybackTimer()
        updateNowPlayingInfo()
    }

    @discardableResult
    private func playLoadedSong() -> Bool {
        guard let player = audioPlayer else { return false }
        guard activateSession() else {
            pauseLoadedSong()
            return false
        }
        guard player.play() else {
            playbackError = "Cannot play “\(currentSong?.title ?? "this song")”. Try again or reimport the file."
            pauseLoadedSong()
            return false
        }
        playbackError = nil
        isPaused = false
        restoredPosition = false
        if !recordedPlay, let currentSong {
            history.record(currentSong.listeningID)
            recordedPlay = true
        }
        savePosition()
        startPlaybackTimer()
        updateNowPlayingInfo()
        return true
    }

    public func skip() {
        cancelTransition()
        guard !queue.songs.isEmpty else { return }
        if loadSong(at: queue.index(stepping: 1), avoidingCurrent: true) { playLoadedSong() }
    }

    public func previous() {
        cancelTransition()
        guard !queue.songs.isEmpty else { return }
        if loadSong(at: queue.index(stepping: -1), step: -1, avoidingCurrent: true) { playLoadedSong() }
    }

    /// Back to the start of the song, or to the previous one in its first three seconds.
    func rewind() {
        if (audioPlayer?.currentTime ?? 0) > 3 { seek(to: 0) } else { previous() }
    }

    public func play(song: Song) {
        let id = song.listeningID
        guard let index = queue.songs.firstIndex(where: { $0.listeningID == id }) else { return }
        cancelTransition()
        if prepareSong(at: index) { playLoadedSong() }
    }

    func playFromLibrary(_ song: Song, songs: [Song]) {
        let id = song.listeningID
        guard songs.contains(where: { $0.listeningID == id }) else { return }
        useLibraryQueue(songs)
        play(song: song)
    }

    /// Switches to a playlist, or the library for nil. Playing music keeps playing and paused music stays paused.
    /// When no song fits the current context, all of them queue.
    func activate(playlist id: Playlist.ID?, songs library: [Song]) {
        guard !library.isEmpty else { return }
        let wasPlaying = !isPaused
        cancelTransition()
        playlists.activate(id)
        queue.startOver()
        resolveQueue(context: currentContext, shuffle: isShuffled, songs: library)
        if queue.ordered.isEmpty { useLibraryQueue(playable(library)) }
        settleQueue(keepCurrentSong: true, autoplay: wasPlaying)
    }

    func playNext(_ song: Song) {
        guard currentSong?.listeningID != song.listeningID else { return }
        hasLibrarySongs = true
        queue.playNext(song)
        if let context = song.modelContext { retainedModelContexts[ObjectIdentifier(context)] = context }
        if audioPlayer == nil { loadSong(at: 0) }
    }

    /// `previous` is the song it goes after, or nil for the front of what is coming.
    func moveInQueue(_ song: Song, after previous: Song?) {
        queue.move(song.listeningID, after: previous?.listeningID)
    }

    func removeFromQueue(_ songs: [Song]) {
        let wasOutside = queue.currentIndex == nil
        queue.remove(Set(songs.map(\.listeningID)), current: currentSong)
        // With nothing left to fade to, the current song keeps playing.
        if wasOutside, queue.currentIndex != nil, fadingOutPlayerID != nil { cancelTransition() }
    }

    func clearUpcomingSongs() { removeFromQueue(upcomingSongs) }

    func cycleRepeatMode() { queue.cycleRepeatMode() }

    func setSleepTimer(minutes: Int) {
        sleepTask?.cancel()
        sleepTask = nil
        sleepTimerEnd = nil
        guard minutes > 0 else { return }
        let seconds = Double(minutes) * 60
        sleepTimerEnd = Date().addingTimeInterval(seconds)
        sleepTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.sleepTimerEnd = nil
            self.cancelTransition()
            self.pauseLoadedSong()
        }
    }

    public func toggleShuffle() {
        let wasPlaying = !isPaused
        cancelTransition()
        queue.toggleShuffle(history: history)
        settleQueue(keepCurrentSong: true, autoplay: wasPlaying)
    }

    public func seek(to time: TimeInterval) {
        guard time.isFinite, let player = audioPlayer else { return }
        cancelTransition()
        player.currentTime = min(songLength, max(0, time))
        currentTime = player.currentTime
        savePosition()
        updateNowPlayingInfo()
    }

    private func savePosition() {
        guard let positionStore, let loadedID = queue.loadedID, let audioPlayer else { return }
        positionStore.set(["song": loadedID, "time": audioPlayer.currentTime], forKey: Self.positionKey)
    }

    private func restorePosition(from library: [Song]) -> Bool {
        let songs = playable(library)
        guard let saved = positionStore?.dictionary(forKey: Self.positionKey), let id = saved["song"] as? String,
              let time = saved["time"] as? Double, time.isFinite, time >= 0,
              let song = songs.first(where: { $0.listeningID == id }) else { return false }
        var index = queue.songs.firstIndex { $0 === song }
        if index == nil {
            useLibraryQueue(songs)
            index = queue.songs.firstIndex { $0 === song }
        }
        guard let index, prepareSong(at: index) else { return false }
        restoredPosition = true
        seek(to: time < songLength ? time : 0)
        return true
    }

    @discardableResult
    private func loadSong(at index: Int, step: Int = 1, avoidingCurrent: Bool = false,
                          wrap: Bool = true) -> Bool {
        queue.candidates(from: index, step: step, avoidingCurrent: avoidingCurrent, wraps: wrap)
            .contains { prepareSong(at: $0) }
    }

    private func prepareSong(at index: Int) -> Bool {
        guard queue.songs.indices.contains(index) else { return false }
        let song = queue.songs[index]
        let isPicked = queue.takeTurn(song)
        guard prepare(song, at: index) else { return false }
        queue.finishTurn(song, isPicked: isPicked)
        return true
    }

    private func prepare(_ song: Song, at index: Int?) -> Bool {
        do {
            let prepared: any SongPlayer
            if let playerFactory {
                prepared = try playerFactory(song)
            } else {
                guard let url = Self.url(for: song, in: musicDirectory) else {
                    throw LibraryFailure("The audio file is missing. Reimport it from Files.")
                }
                // The engine carries the equalizer.
                prepared = try EnginePlayer(url: url)
            }
            guard prepared.prepareToPlay(), prepared.duration.isFinite, prepared.duration > 0 else {
                throw LibraryFailure("The audio file could not be prepared. Reimport a valid audio file.")
            }
            clearPlayer()
            (prepared as? AVAudioPlayer)?.delegate = self
            if let engine = prepared as? EnginePlayer {
                let playerID = ObjectIdentifier(engine)
                engine.onFinish = { [weak self] flag in self?.playerFinished(playerID, successfully: flag) }
            }
            audioPlayer = prepared
            currentSong = song
            playingModelContext = song.modelContext
            queue.load(song, at: index)
            songLength = prepared.duration
            currentTime = prepared.currentTime
            playbackError = nil
            updateNowPlayingInfo()
            loadArtwork(for: song)
            return true
        } catch {
            clearPlayer()
            queue.unload(at: index)
            playbackError = "Cannot load “\(song.title)”: \(error.localizedDescription)"
            Log.playback.error("Audio load failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private func clearPlayer() {
        stopPlaybackTimer()
        artworkTask?.cancel()
        artworkTask = nil
        artwork = nil
        (audioPlayer as? AVAudioPlayer)?.delegate = nil
        audioPlayer?.stop()
        audioPlayer = nil
        recordedPlay = false
        currentSong = nil
        playingModelContext = nil
        queue.unload()
        isPaused = true
        currentTime = 0
        songLength = 0
        updateNowPlayingInfo()
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let playerID = ObjectIdentifier(player)
        Task { @MainActor [weak self] in self?.playerFinished(playerID, successfully: flag) }
    }

    private func playerFinished(_ playerID: ObjectIdentifier, successfully flag: Bool) {
        guard let current = audioPlayer,
              ObjectIdentifier(current) == playerID, !isPaused,
              !current.isPlaying, fadingOutPlayerID != playerID else { return }
        cancelTransition()
        guard flag else {
            playbackError = "Playback stopped unexpectedly. Try again or reimport this song."
            pauseLoadedSong()
            return
        }
        switch queue.ending {
        case .replay:
            seek(to: 0)
            recordedPlay = false
            playLoadedSong()
        case .stop:
            pauseLoadedSong()
            seek(to: 0)
        case .next(let index, let wraps):
            if loadSong(at: index, wrap: wraps) { playLoadedSong() }
        case nil:
            skip()
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        let playerID = ObjectIdentifier(player)
        let message = error?.localizedDescription ?? "The audio file could not be decoded."
        Task { @MainActor [weak self] in
            guard let self, let current = self.audioPlayer,
                  ObjectIdentifier(current) == playerID else { return }
            self.cancelTransition()
            self.playbackError = "\(message) Reimport this song."
            self.pauseLoadedSong()
        }
    }

    private func startPlaybackTimer() {
        stopPlaybackTimer()
        guard progressVisible, !isPaused, let audioPlayer,
              !managesSystemAudio || UIApplication.shared.applicationState != .background else { return }
        currentTime = audioPlayer.currentTime
        playbackTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            MainActor.assumeIsolated {
                guard let player = self.audioPlayer else { return }
                self.currentTime = player.currentTime
                if !player.isPlaying { self.stopPlaybackTimer() }
            }
        }
        playbackTimer?.tolerance = 0.1
    }

    private func stopPlaybackTimer() {
        playbackTimer?.invalidate()
        playbackTimer = nil
    }
}

// MARK: - Library files
extension AudioPlayerManager {
    nonisolated static var importedMusicDirectory: URL { LibraryImporter.importedMusicDirectory }

    static func url(for song: Song, in directory: URL = importedMusicDirectory) -> URL? {
        LibraryImporter.url(for: song, in: directory)
    }

    nonisolated static func url(fileName: String, imported: Bool, in directory: URL = importedMusicDirectory) -> URL? {
        LibraryImporter.url(fileName: fileName, imported: imported, in: directory)
    }

    var musicDirectory: URL { importer.musicDirectory }
    var isImporting: Bool { importer.isImporting }
    var importSession: ImportSession? { importer.importSession }
    var importReport: String? { importer.importReport }
    var libraryProblem: String? { importer.libraryProblem }

    func reportLibraryProblem(_ message: String) { importer.reportLibraryProblem(message) }
    func clearLibraryProblem() { importer.clearLibraryProblem() }
    func cancelImport() { importer.cancelImport() }
    func clearImportSession() { importer.clearImportSession() }

    func loadSongsFromBundle(modelContext: ModelContext) -> [Song] {
        importer.loadSongsFromBundle(modelContext: modelContext)
    }

    func importSongs(from urls: [URL], modelContext: ModelContext, replacingExisting: Bool = false) async {
        await importer.importSongs(from: urls, modelContext: modelContext, replacingExisting: replacingExisting)
    }

    func replaceDuplicate(_ issue: ImportIssue, modelContext: ModelContext) async {
        await importer.replaceDuplicate(issue, modelContext: modelContext)
    }

    @discardableResult
    func deleteImportedSong(_ song: Song, modelContext: ModelContext) -> Bool {
        importer.deleteImportedSong(song, modelContext: modelContext)
    }
}
