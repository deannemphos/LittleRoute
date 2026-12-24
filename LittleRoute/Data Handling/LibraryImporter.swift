import AVFoundation
import Foundation
import Observation
import SwiftData
import os

/// Adds, repairs and deletes the library's audio files. Every change is staged first and undone if saving fails.
@MainActor
@Observable
final class LibraryImporter {
    /// Something went wrong with the library's files, in words worth showing.
    private(set) var libraryProblem: String?
    /// A plain-text account of the last library change, for the log.
    private(set) var importReport: String? {
        didSet { if let importReport { Log.library.info("\(importReport, privacy: .private)") } }
    }
    private(set) var isImporting = false
    /// The current import, or the last one until its results are dismissed.
    private(set) var importSession: ImportSession?

    @ObservationIgnored weak var audio: AudioPlayerManager?
    @ObservationIgnored let musicDirectory: URL
    @ObservationIgnored private var importTask: Task<Void, Never>?
    @ObservationIgnored private var pendingImports = 0
    @ObservationIgnored private var importGeneration: UInt = 0
    @ObservationIgnored private let saveChanges: (ModelContext) throws -> Void

    init(musicDirectory: URL, saveChanges: @escaping (ModelContext) throws -> Void) {
        self.musicDirectory = musicDirectory
        self.saveChanges = saveChanges
    }

    func reportLibraryProblem(_ message: String) {
        libraryProblem = message
    }

    func clearLibraryProblem() {
        libraryProblem = nil
    }

    nonisolated static var importedMusicDirectory: URL {
        #if DEBUG
        if SampleLibrary.isRequested { return SampleLibrary.directory }
        #endif
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Music", isDirectory: true)
    }

    nonisolated static func importedURL(fileName: String, in directory: URL) -> URL? {
        guard !fileName.isEmpty, fileName != ".", fileName != "..",
              !fileName.contains("/"), !fileName.contains("\\"), !fileName.contains("\0") else { return nil }
        return directory.appendingPathComponent(fileName)
    }

    nonisolated private static func bundledURL(fileName: String) -> URL? {
        let file = fileName as NSString
        return Bundle.main.url(forResource: file.deletingPathExtension, withExtension: file.pathExtension,
                               subdirectory: "Music")
    }

    static func url(for song: Song, in directory: URL = importedMusicDirectory) -> URL? {
        url(fileName: song.audioFileName, imported: song.isImported, in: directory)
    }

    /// Nil when the file is missing.
    nonisolated static func url(fileName: String, imported: Bool, in directory: URL = importedMusicDirectory) -> URL? {
        guard imported else { return bundledURL(fileName: fileName) }
        guard let url = importedURL(fileName: fileName, in: directory),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    func loadSongsFromBundle(modelContext: ModelContext) -> [Song] {
        let writer = ModelContext(modelContext.container)
        writer.autosaveEnabled = false
        do {
            guard let folder = Bundle.main.resourceURL?.appendingPathComponent("Music", isDirectory: true) else {
                throw LibraryFailure("Bundled Music folder is unavailable.")
            }
            let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension.lowercased() == "mp3" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            var byName = Dictionary(try writer.fetch(FetchDescriptor<Song>()).map { ($0.songName, $0) },
                                    uniquingKeysWith: { first, _ in first })
            for file in files {
                let name = file.deletingPathExtension().lastPathComponent
                if byName[name] != nil { continue }
                let song = Song(title: name, songName: name, artist: Song.unknownArtist,
                                locations: [MusicContext.all.storageKey])
                writer.insert(song)
                byName[name] = song
            }
            try saveChanges(writer)
            return Array(byName.values).sorted { $0.songName < $1.songName }
        } catch {
            writer.rollback()
            reportLibraryProblem("The songs that come with LittleRoute couldn't be loaded. Close it and open it again. \(error.localizedDescription)")
            return []
        }
    }

    func cancelImport() {
        importGeneration &+= 1
    }

    func clearImportSession() {
        guard importSession?.isFinished == true else { return }
        importSession = nil
    }

    /// Installs the picked file again over the song it is identical to, which repairs damaged audio and
    /// reads the tags again. The song keeps its contexts, favorite, playlists and history.
    func replaceDuplicate(_ issue: ImportIssue, modelContext: ModelContext) async {
        guard !isImporting, issue.kind == .duplicate,
              importSession?.issues.contains(issue) == true else { return }
        let outcome = await runImport(from: [issue.source], modelContext: modelContext,
                                      replacingExisting: true, target: issue.songID, reports: false)
        guard let index = importSession?.issues.firstIndex(of: issue) else { return }
        if let failure = outcome?.issues.first {
            importSession?.issues[index] = failure
        } else if outcome?.added.isEmpty == false {
            importSession?.issues.remove(at: index)
        }
    }

    func importSongs(from urls: [URL], modelContext: ModelContext,
                            replacingExisting: Bool = false) async {
        await runImport(from: urls, modelContext: modelContext, replacingExisting: replacingExisting, reports: true)
    }

    /// `target` is the only song a replacement may touch.
    /// `reports` publishes progress as `importSession`; a replacement leaves the open results alone.
    @discardableResult
    private func runImport(from urls: [URL], modelContext: ModelContext, replacingExisting: Bool,
                           target: String? = nil, reports: Bool) async -> ImportSession? {
        let previous = importTask
        let generation = importGeneration
        pendingImports += 1
        isImporting = true
        let task = Task { @MainActor [weak self] in
            await previous?.value
            guard let self, previous == nil || generation == self.importGeneration else { return nil as ImportSession? }
            return await self.performImport(from: urls, container: modelContext.container,
                                            replacingExisting: replacingExisting, target: target,
                                            generation: generation, reports: reports)
        }
        importTask = Task { _ = await task.value }
        let session = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        pendingImports -= 1
        if pendingImports == 0 {
            importTask = nil
            isImporting = false
        }
        return session
    }

    private struct ImportSummary {
        var imported = 0
        var replaced = 0
        var skipped = 0
        var failed = 0
        var examples: [String] = []
        var notes: [String] = []
        var cancelled = false
        /// Failures that leave a recovery copy behind or stop the library from being read.
        var problems: [String] = []

        mutating func fail(_ message: String, recovery: Bool = false) {
            failed += 1
            if recovery {
                problems.append(message)
                if examples.count == 3 { examples.removeLast() }
                examples.insert(message, at: 0)
            }
            else if examples.count < 3 { examples.append(message) }
        }

        var text: String {
            var lines = ["\(imported) imported, \(replaced) replaced/repaired, \(skipped) duplicates skipped, \(failed) failed."]
            if cancelled { lines.insert("Import cancelled. Completed changes were kept.", at: 0) }
            lines += examples
            if failed > examples.count { lines.append("…and \(failed - examples.count) more failures.") }
            if skipped > 0 { lines.append("Existing audio and contexts kept.") }
            return (lines + notes).joined(separator: "\n")
        }
    }

    private func performImport(from urls: [URL], container: ModelContainer, replacingExisting: Bool,
                               target: String?, generation: UInt, reports: Bool) async -> ImportSession {
        var summary = ImportSummary()
        var session = ImportSession(total: urls.count, isFirst: audio?.hasLibrarySongs != true) {
            didSet { if reports { importSession = session } }
        }
        if reports { importSession = session }
        var changed: Set<String> = []
        importReport = nil
        var lastUpdate = ContinuousClock.now
        let writer = ModelContext(container)
        writer.autosaveEnabled = false
        do {
            try await Self.prepareDirectory(musicDirectory)
            var index = try await makeIndex(in: writer)
            for source in urls {
                if lastUpdate.duration(to: .now) >= .milliseconds(100) {
                    await Task.yield()
                    lastUpdate = .now
                }
                guard generation == importGeneration, !Task.isCancelled else {
                    summary.cancelled = true
                    break
                }
                defer {
                    if !summary.cancelled { session.done += 1 }
                }
                func leaveOut(_ reason: String, _ kind: ImportIssue.Kind = .failed, song: Song? = nil) {
                    session.issues.append(ImportIssue(kind: kind, name: song?.title ?? source.lastPathComponent,
                                                      reason: reason, source: source, songID: song?.listeningID))
                }
                let name = source.deletingPathExtension().lastPathComponent
                let fileExtension = source.pathExtension.lowercased()
                guard AudioFile.isSupported(source) else {
                    summary.fail("\(source.lastPathComponent): This type of file is not supported.")
                    leaveOut("Not supported")
                    continue
                }
                guard Self.importedURL(fileName: name, in: musicDirectory) != nil else {
                    summary.fail("\(source.lastPathComponent): Rename the file before importing.")
                    leaveOut("Name can't be used")
                    continue
                }
                let staged = musicDirectory.appendingPathComponent(".import-\(UUID().uuidString).\(fileExtension)")
                var installed: URL?
                var backup: URL?
                do {
                    let file = try await Self.stage(source, as: staged)
                    let identical = await songs(identicalTo: file, in: &index)
                    guard generation == importGeneration, !Task.isCancelled else {
                        Self.removeFile(staged, notes: &summary.notes)
                        summary.cancelled = true
                        break
                    }
                    let existing: Song?
                    if let target {
                        existing = identical.first { $0.listeningID == target }
                        guard existing != nil else {
                            throw LibraryFailure("The file is no longer the same as the song.", reason: "The file has changed")
                        }
                    } else {
                        existing = identical.first { isMissingAudio($0) } ?? identical.first
                            ?? songMissingAudio(named: name, fileExtension: fileExtension, file: file, in: index.songs)
                    }
                    if let existing, existing.isImported, !replacingExisting, !isMissingAudio(existing) {
                        Self.removeFile(staged, notes: &summary.notes)
                        summary.skipped += 1
                        leaveOut("Already here", .duplicate, song: existing)
                        continue
                    }
                    var songName = existing?.songName ?? name
                    var fileName = existing?.audioFileName ?? ""
                    if existing?.isImported != true {
                        let free = freeName(for: songName, fileExtension: fileExtension, besides: existing, in: index)
                        if existing == nil { songName = free }
                        fileName = "\(free).\(fileExtension)"
                    }
                    guard let destination = Self.importedURL(fileName: fileName, in: musicDirectory) else {
                        throw LibraryFailure("The filename can't be used.", reason: "Name can't be used")
                    }
                    backup = try await Self.installStagedFile(staged, at: destination)
                    installed = destination
                    let song = existing ?? Song(title: name, songName: songName, artist: Song.unknownArtist,
                                                locations: [MusicContext.all.storageKey])
                    if existing == nil { writer.insert(song) }
                    song.isImported = true
                    song.fileName = fileName
                    song.title = file.title ?? song.title
                    song.artist = file.artist ?? song.artist ?? Song.unknownArtist
                    song.describe(with: file)
                    try saveChanges(writer)
                    if existing != nil { CoverArt.forget(fileName) }
                    index.add(song, hash: file.contentHash)
                    changed.insert(song.listeningID)
                    session.added.append(.init(name: songName, fileName: fileName, title: song.title,
                                               artist: song.artist ?? "Unknown artist"))
                    if existing == nil { summary.imported += 1 } else { summary.replaced += 1 }
                    if let backup { Self.removeFile(backup, notes: &summary.notes) }
                    let warning = "Audio imported; tags could not be read."
                    if file.tagsFailed, !summary.notes.contains(warning) { summary.notes.append(warning) }
                } catch {
                    let message = "\(name): \(error.localizedDescription) Try importing again."
                    if let installed {
                        writer.rollback()
                        do { try Self.restoreFile(at: installed, backup: backup) }
                        catch {
                            let note = "Recovery failed: \(error.localizedDescription). Keep \(backup?.lastPathComponent ?? installed.lastPathComponent) for recovery."
                            summary.notes.append(note)
                            summary.problems.append(note)
                        }
                    }
                    Self.removeFile(staged, notes: &summary.notes)
                    summary.fail(message, recovery: (error as? LibraryFailure)?.recovery == true)
                    leaveOut((error as? LibraryFailure)?.reason ?? "Couldn't be saved")
                    if installed != nil { index = try await makeIndex(in: writer) }
                }
            }
            if summary.imported + summary.replaced > 0 {
                let songs = try writer.fetch(FetchDescriptor<Song>())
                audio?.libraryChanged(to: songs, reinstalled: changed)
            }
        } catch {
            summary.fail("Library could not be read or updated: \(error.localizedDescription). Import stopped; reopen LittleRoute before retrying.", recovery: true)
        }
        if !summary.problems.isEmpty { reportLibraryProblem(summary.problems.joined(separator: "\n")) }
        session.isFinished = true
        importReport = summary.text
        return session
    }

    /// What the library already holds, for telling duplicates from new songs that share a name.
    private struct LibraryIndex {
        var songs: [Song] = []
        var byHash: [String: [Song]] = [:]
        /// Songs without a saved hash, by file size. Only a file of the same size can be identical.
        var unhashed: [Int: [(song: Song, url: URL)]] = [:]
        /// Every song and file name in use, ignoring case.
        var names: Set<String> = []

        static func key(_ name: String) -> String {
            name.precomposedStringWithCanonicalMapping.folding(options: .caseInsensitive, locale: nil)
        }

        static func keys(of song: Song) -> [String] {
            [key(song.songName), key((song.audioFileName as NSString).deletingPathExtension)]
        }

        mutating func add(_ song: Song, hash: String?) {
            if !songs.contains(where: { $0 === song }) { songs.append(song) }
            names.formUnion(Self.keys(of: song))
            if let hash, byHash[hash]?.contains(where: { $0 === song }) != true { byHash[hash, default: []].append(song) }
        }
    }

    private func makeIndex(in context: ModelContext) async throws -> LibraryIndex {
        var index = LibraryIndex()
        let songs = try context.fetch(FetchDescriptor<Song>())
        index.songs = songs
        var unhashed: [(song: Song, url: URL)] = []
        for song in songs {
            index.names.formUnion(LibraryIndex.keys(of: song))
            if let hash = song.contentHash {
                index.byHash[hash, default: []].append(song)
            } else if let url = Self.url(for: song, in: musicDirectory) {
                unhashed.append((song, url))
            }
        }
        let sizes = await AudioFile.sizes(of: unhashed.map { $0.url })
        for (entry, size) in zip(unhashed, sizes) {
            if let size { index.unhashed[size, default: []].append(entry) }
        }
        return index
    }

    /// Songs with the same audio, byte for byte. Imported songs come first.
    private func songs(identicalTo file: AudioFile, in index: inout LibraryIndex) async -> [Song] {
        for (song, url) in index.unhashed.removeValue(forKey: file.size) ?? [] {
            do {
                let hash = try await AudioFile.hash(of: url)
                index.add(song, hash: hash)
            } catch {
                Log.library.error("Could not compare a song: \(error.localizedDescription, privacy: .private)")
            }
        }
        // A repaired song can still be listed under the hash of its old audio.
        let identical = (index.byHash[file.contentHash] ?? []).filter { ($0.contentHash ?? file.contentHash) == file.contentHash }
        return identical.filter(\.isImported) + identical.filter { !$0.isImported }
    }

    private func isMissingAudio(_ song: Song) -> Bool {
        Self.url(for: song, in: musicDirectory) == nil
    }

    /// The song this file was imported as before its audio went missing. The tags must agree as well,
    /// because another album can use the same file name.
    private func songMissingAudio(named name: String, fileExtension: String, file: AudioFile, in songs: [Song]) -> Song? {
        guard let song = songs.first(where: { $0.songName == name }), isMissingAudio(song),
              (song.audioFileName as NSString).pathExtension == fileExtension,
              song.title == file.title ?? name,
              song.artist ?? Song.unknownArtist == file.artist ?? Song.unknownArtist,
              song.album == nil || song.album == file.album else { return nil }
        return song
    }

    /// The name itself, or the first of "name 2", "name 3" that no song and no file has.
    private func freeName(for name: String, fileExtension: String, besides song: Song?, in index: LibraryIndex) -> String {
        let taken = index.names.subtracting(song.map { LibraryIndex.keys(of: $0) } ?? [])
        func isFree(_ candidate: String) -> Bool {
            let fileName = "\(candidate).\(fileExtension)"
            return !taken.contains(LibraryIndex.key(candidate))
                && !FileManager.default.fileExists(atPath: musicDirectory.appendingPathComponent(fileName).path)
                && (song != nil || Self.bundledURL(fileName: "\(candidate).mp3") == nil)
        }
        var candidate = name
        var number = 2
        while !isFree(candidate) {
            candidate = "\(name) \(number)"
            number += 1
        }
        return candidate
    }

    nonisolated private static func prepareDirectory(_ directory: URL) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    nonisolated private static func stage(_ source: URL, as staged: URL) async throws -> AudioFile {
        let accessing = source.startAccessingSecurityScopedResource()
        defer { if accessing { source.stopAccessingSecurityScopedResource() } }
        do { try coordinatedCopy(from: source, to: staged) }
        catch { throw LibraryFailure(error.localizedDescription, reason: "Can't be opened") }
        do {
            let player = try AVAudioPlayer(contentsOf: staged)
            guard player.prepareToPlay(), player.duration > 0 else { throw CocoaError(.fileReadCorruptFile) }
            return try await AudioFile.read(at: staged)
        } catch {
            throw LibraryFailure(error.localizedDescription, reason: "Can't be played")
        }
    }

    nonisolated private static func coordinatedCopy(from source: URL, to destination: URL) throws {
        var coordinatorError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: source, options: .forUploading, error: &coordinatorError) { url in
            do { try FileManager.default.copyItem(at: url, to: destination) }
            catch { copyError = error }
        }
        if let coordinatorError { throw coordinatorError }
        if let copyError { throw copyError }
    }

    nonisolated private static func installStagedFile(_ staged: URL, at destination: URL) async throws -> URL? {
        let files = FileManager.default
        guard files.fileExists(atPath: destination.path) else {
            try files.moveItem(at: staged, to: destination)
            return nil
        }
        let backup = destination.deletingLastPathComponent()
            .appendingPathComponent(".recovery-\(UUID().uuidString)-\(destination.lastPathComponent)")
        do {
            _ = try files.replaceItemAt(destination, withItemAt: staged, backupItemName: backup.lastPathComponent,
                                       options: .withoutDeletingBackupItem)
        } catch {
            let replacementError = error
            if files.fileExists(atPath: backup.path) {
                do { try restoreFile(at: destination, backup: backup) }
                catch {
                    throw LibraryFailure("Replacement failed: \(replacementError.localizedDescription). Recovery failed: \(error.localizedDescription). Keep \(backup.lastPathComponent) for recovery.", recovery: true)
                }
            }
            throw replacementError
        }
        return backup
    }

    nonisolated private static func restoreFile(at destination: URL, backup: URL?) throws {
        let files = FileManager.default
        if let backup {
            if files.fileExists(atPath: destination.path) {
                _ = try files.replaceItemAt(destination, withItemAt: backup)
            } else {
                try files.moveItem(at: backup, to: destination)
            }
        } else {
            try files.removeItem(at: destination)
        }
    }

    nonisolated private static func removeFile(_ file: URL, notes: inout [String]) {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do { try FileManager.default.removeItem(at: file) }
        catch { notes.append("Could not remove \(file.lastPathComponent): \(error.localizedDescription). The recovery copy is safe to keep.") }
    }

    @discardableResult
    func deleteImportedSong(_ song: Song, modelContext: ModelContext) -> Bool {
        guard !isImporting else {
            importReport = "Wait for importing to finish before deleting a song."
            return false
        }
        let writer = ModelContext(modelContext.container)
        writer.autosaveEnabled = false
        var recovery: URL?
        var destination: URL?
        do {
            let songs = try writer.fetch(FetchDescriptor<Song>())
            let deletedID = song.listeningID
            guard let stored = songs.first(where: { $0.listeningID == deletedID }), stored.isImported,
                  let file = Self.importedURL(fileName: stored.audioFileName, in: musicDirectory) else {
                throw LibraryFailure("Only imported songs can be removed. Reopen My Music and retry.")
            }
            destination = file
            if FileManager.default.fileExists(atPath: file.path) {
                let staged = musicDirectory.appendingPathComponent(".recovery-\(UUID().uuidString)-\(file.lastPathComponent)")
                try FileManager.default.moveItem(at: file, to: staged)
                recovery = staged
            }
            let bundledName = "\(stored.songName).mp3"
            let restoresBundle = Self.bundledURL(fileName: bundledName) != nil
            if restoresBundle {
                stored.isImported = false
                stored.title = stored.songName
                stored.artist = Song.unknownArtist
                stored.fileName = bundledName
                stored.clearDescription()
            } else {
                writer.delete(stored)
            }
            try saveChanges(writer)
            audio?.history.forget(deletedID)
            audio?.playlists.forget(deletedID)
            CoverArt.forget(file.lastPathComponent)
            var notes: [String] = []
            if let recovery { Self.removeFile(recovery, notes: &notes) }
            importReport = ([restoresBundle ? "Imported copy removed; the bundled song and its tags were kept." : "Song deleted. Import the original file to add it again."] + notes).joined(separator: "\n")
            // Use the whole library, not the current search results.
            audio?.reloadQueue(songs: restoresBundle ? songs : songs.filter { $0 !== stored })
            return true
        } catch {
            writer.rollback()
            var message = "Could not delete the song: \(error.localizedDescription). The library entry was kept."
            if let recovery, let destination {
                do { try FileManager.default.moveItem(at: recovery, to: destination) }
                catch { message += " Restore failed: \(error.localizedDescription). Your audio is kept at \(recovery.lastPathComponent); keep that file for recovery." }
            }
            importReport = message
            reportLibraryProblem(message)
            return false
        }
    }
}

struct LibraryFailure: LocalizedError {
    let message: String
    let recovery: Bool
    /// The same in two to five words, for the import results.
    let reason: String?
    init(_ message: String, recovery: Bool = false, reason: String? = nil) {
        self.message = message
        self.recovery = recovery
        self.reason = reason
    }
    var errorDescription: String? { message }
}
