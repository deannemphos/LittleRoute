import Foundation

/// Music picked by hand stays with its context until released.
enum ContextHold {
    static let key = "contextLocked"
    static let contextKey = "heldContext"

    static func remember(_ context: MusicContext, in defaults: UserDefaults = .standard) {
        defaults.set(context.storageKey, forKey: contextKey)
    }

    static func remembered(in defaults: UserDefaults = .standard) -> MusicContext? {
        defaults.string(forKey: contextKey).flatMap(MusicContext.init(storageKey:))
    }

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
    @discardableResult
    static func play(_ context: MusicContext, from playlist: Playlist.ID?, songs library: [Song],
                     audio: AudioPlayerManager, in defaults: UserDefaults = .standard) -> Bool {
        let matches = library.filter { $0.isTagged(context) }
        guard !matches.isEmpty else { return false }
        audio.playlists.activate(playlist)
        if let playlist = audio.playlists.active, playlist.members(of: matches).isEmpty {
            audio.playlists.activate(nil)
        }
        remember(context, in: defaults)
        hold(in: defaults)
        audio.switchContext(to: context, songs: library, fadeDuration: 0)
        if audio.isPaused { audio.musicPlayPause() }
        return true
    }
}
