import Foundation
import SwiftData
import os

/// Reads length, album, track number and fingerprint, once, for songs saved without them.
@MainActor
enum LibraryBackfill {
    private static let batchSize = 20

    static func run(in context: ModelContext, audio: AudioPlayerManager) async {
        do {
            var waiting = try unread(in: context).compactMap { song in
                AudioPlayerManager.url(for: song, in: audio.musicDirectory).map { (id: song.listeningID, url: $0) }
            }
            while !waiting.isEmpty {
                try Task.checkCancellation()
                guard !audio.isImporting else {
                    try await Task.sleep(for: .seconds(1))
                    continue
                }
                let files = await read(Array(waiting.prefix(batchSize)))
                guard !audio.isImporting else { continue }
                waiting.removeFirst(min(batchSize, waiting.count))
                try save(files, in: context)
            }
        } catch is CancellationError {
        } catch {
            Log.library.error("Song details not saved; trying again at the next launch: \(String(describing: error), privacy: .private)")
        }
    }

    private static func unread(in context: ModelContext) throws -> [Song] {
        try context.fetch(FetchDescriptor(predicate: #Predicate<Song> { $0.isImported && $0.duration == nil }))
    }

    /// Fetches again, because songs can be deleted while their files are read.
    private static func save(_ files: [String: AudioFile], in context: ModelContext) throws {
        let songs = try unread(in: context).compactMap { song in files[song.listeningID].map { (song: song, file: $0) } }
        guard !songs.isEmpty else { return }
        for (song, file) in songs { song.describe(with: file) }
        do {
            try context.save()
        } catch {
            for (song, _) in songs { song.clearDescription() }
            throw error
        }
    }

    nonisolated private static func read(_ songs: [(id: String, url: URL)]) async -> [String: AudioFile] {
        var files: [String: AudioFile] = [:]
        for song in songs where !Task.isCancelled {
            do { files[song.id] = try await AudioFile.read(at: song.url) }
            catch { Log.library.error("Song details unavailable: \(error.localizedDescription, privacy: .private)") }
        }
        return files
    }
}
