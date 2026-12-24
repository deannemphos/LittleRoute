import Accelerate
import AVFoundation
import Foundation
import SwiftData
import os

extension SongTraits {
    /// Nil when cancelled, so half a reading is never kept.
    static func read(at url: URL) async -> SongTraits? {
        guard !Task.isCancelled else { return nil }
        let style = await AudioFile.style(at: url)
        let level = autoreleasepool { loudness(at: url) }
        return Task.isCancelled ? nil : SongTraits(genre: style.genre, tempo: style.tempo, loudness: level)
    }

    /// Average level over three five-second excerpts.
    static func loudness(at url: URL) -> Double? {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0 else { return nil }
        let frames = AVAudioFrameCount(file.processingFormat.sampleRate * 5)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames) else { return nil }
        var power = 0.0
        var count = 0.0
        for place in [0.2, 0.45, 0.7] {
            guard !Task.isCancelled else { return nil }
            file.framePosition = AVAudioFramePosition(Double(file.length) * place)
            guard (try? file.read(into: buffer, frameCount: frames)) != nil, buffer.frameLength > 0,
                  let channels = buffer.floatChannelData else { continue }
            for channel in 0..<Int(buffer.format.channelCount) {
                let samples = UnsafeBufferPointer(start: channels[channel], count: Int(buffer.frameLength))
                power += Double(vDSP.meanSquare(samples)) * Double(samples.count)
                count += Double(samples.count)
            }
        }
        guard count > 0, power > 0 else { return nil }
        let level = 10 * log10(power / count)
        return level > -60 ? level : nil
    }
}

/// Traits by content hash, kept in Caches so that a file is read once.
actor SongTraitsCache {
    struct File: Sendable {
        let id: PersistentIdentifier
        let hash: String?
        let url: URL
    }

    static let shared = SongTraitsCache(file: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("SongTraits-1.json"))

    private let file: URL
    private var stored: [String: SongTraits]?
    private var needsSaving = false

    init(file: URL) { self.file = file }

    func known(_ hashes: [String]) -> [String: SongTraits] {
        let traits = load()
        return hashes.reduce(into: [:]) { $0[$1] = traits[$1] }
    }

    func read(_ files: [File]) async -> [PersistentIdentifier: SongTraits] {
        let found = await withTaskGroup(of: (PersistentIdentifier, SongTraits?).self) { group in
            for file in files {
                group.addTask(priority: .utility) { (file.id, await SongTraits.read(at: file.url)) }
            }
            var found: [PersistentIdentifier: SongTraits] = [:]
            for await (id, traits) in group { found[id] = traits }
            return found
        }
        for file in files {
            if let hash = file.hash, let traits = found[file.id] { remember(traits, for: hash) }
        }
        return found
    }

    func save() {
        guard needsSaving, let stored else { return }
        do {
            try JSONEncoder().encode(stored).write(to: file, options: .atomic)
            needsSaving = false
        } catch {
            Log.library.debug("Song traits not saved")
        }
    }

    private func remember(_ traits: SongTraits, for hash: String) {
        var all = load()
        all[hash] = traits
        stored = all
        needsSaving = true
    }

    private func load() -> [String: SongTraits] {
        if let stored { return stored }
        let saved = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: SongTraits].self, from: $0) } ?? [:]
        stored = saved
        return saved
    }
}
