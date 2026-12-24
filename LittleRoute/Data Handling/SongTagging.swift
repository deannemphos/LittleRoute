import Foundation
import Observation
import SwiftData
import SwiftUI

/// Adds and removes contexts on one song or many. Adding never removes another context.
@MainActor
@Observable
final class SongTagging {
    enum Coverage { case none, some, all }

    struct Removal {
        let context: MusicContext
        let songs: [Song]
    }

    struct Change {
        let song: Song
        let contexts: [MusicContext]
    }

    /// Waiting for a yes, because at least one song would be left without any context.
    var pendingRemoval: Removal?
    var saveError: String?
    @ObservationIgnored private let audio: AudioPlayerManager
    @ObservationIgnored private let save: (ModelContext) throws -> Void

    init(audio: AudioPlayerManager? = nil, save: @escaping (ModelContext) throws -> Void = { try $0.save() }) {
        self.audio = audio ?? .shared
        self.save = save
    }

    static func coverage(of context: MusicContext, in songs: [Song]) -> Coverage {
        let tagged = songs.count { $0.isTagged(context) }
        return tagged == 0 ? .none : (tagged == songs.count ? .all : .some)
    }

    /// Off or partial turns on for every song; on turns off for every song.
    func toggle(_ context: MusicContext, for songs: [Song]) {
        if Self.coverage(of: context, in: songs) == .all {
            remove(context, from: songs)
        } else {
            add(context, to: songs)
        }
    }

    @discardableResult
    func add(_ context: MusicContext, to songs: [Song]) -> Bool {
        apply(context, tagged: true, to: songs)
    }

    /// Gives each song its own contexts, all saved together.
    @discardableResult
    func add(_ changes: [Change]) -> Bool {
        apply(changes, tagged: true)
    }

    func remove(_ context: MusicContext, from songs: [Song]) {
        if songs.contains(where: { $0.isTagged(context) && $0.taggedContexts.allSatisfy { $0 == context } }) {
            pendingRemoval = Removal(context: context, songs: songs)
        } else {
            apply(context, tagged: false, to: songs)
        }
    }

    func confirm(_ removal: Removal) {
        pendingRemoval = nil
        apply(removal.context, tagged: false, to: removal.songs)
    }

    @discardableResult
    private func apply(_ context: MusicContext, tagged: Bool, to songs: [Song]) -> Bool {
        apply(songs.map { Change(song: $0, contexts: [context]) }, tagged: tagged)
    }

    private func apply(_ changes: [Change], tagged: Bool) -> Bool {
        guard !audio.isImporting, let modelContext = changes.first?.song.modelContext else { return false }
        let changed = changes.filter { change in change.contexts.contains { change.song.isTagged($0) != tagged } }
        guard !changed.isEmpty else { return true }
        let previous = changed.map(\.song.locations)
        for change in changed {
            for context in change.contexts { change.song.setTagged(context, tagged) }
        }
        do {
            try save(modelContext)
            let library = try modelContext.fetch(FetchDescriptor<Song>())
            audio.reloadQueue(newContext: audio.currentContext, shuffle: audio.isShuffled, songs: library)
            return true
        } catch {
            for (change, tags) in zip(changed, previous) { change.song.locations = tags }
            saveError = "\(error.localizedDescription) Nothing was changed. Try again."
            return false
        }
    }
}

extension View {
    /// The two dialogs that protect a song's contexts.
    func dialogs(for tagging: SongTagging) -> some View { modifier(TaggingDialogs(tagging: tagging)) }
}

private struct TaggingDialogs: ViewModifier {
    @Bindable var tagging: SongTagging

    func body(content: Content) -> some View {
        content
            .alert("Remove the last context?", isPresented: Binding(
                get: { tagging.pendingRemoval != nil },
                set: { if !$0 { tagging.pendingRemoval = nil } }
            ), presenting: tagging.pendingRemoval) { removal in
                Button("Remove", role: .destructive) { tagging.confirm(removal) }
                Button("Cancel", role: .cancel) {}
            } message: { removal in
                Text(removal.songs.count > 1
                     ? "Some of these songs will only play when you choose them."
                     : "This song will only play when you choose it.")
            }
            .alert("Contexts not saved", isPresented: Binding(
                get: { tagging.saveError != nil },
                set: { if !$0 { tagging.saveError = nil } }
            )) {
                Button("OK") {}
            } message: {
                Text(tagging.saveError ?? "")
            }
    }
}
