import Foundation

/// Music picked by hand stays with its context until released.
enum ContextHold {
    static let key = "contextLocked"

    static func hold(in defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: key)
        Walkthrough.playedByHand()
    }

    static func release(in defaults: UserDefaults = .standard) {
        defaults.set(false, forKey: key)
        Walkthrough.unlocked()
    }

    /// Without a match nothing changes, so the current music plays on.
    @MainActor
    static func play(_ context: MusicContext, songs library: [Song], audio: AudioPlayerManager,
                     in defaults: UserDefaults = .standard) {
        let matches = library.filter { $0.isTagged(context) }
        guard !matches.isEmpty else { return }
        if let playlist = audio.playlists.active, !matches.contains(where: playlist.contains) {
            audio.playlists.activate(nil)
        }
        hold(in: defaults)
        audio.switchContext(to: context, songs: library, fadeDuration: 0)
        if audio.isPaused { audio.musicPlayPause() }
    }
}
