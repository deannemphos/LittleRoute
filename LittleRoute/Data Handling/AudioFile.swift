import AudioToolbox
import AVFoundation
import CryptoKit
import Foundation
import UniformTypeIdentifiers

/// What an audio file says about itself. Reading happens off the main actor.
struct AudioFile: Sendable {
    static let extensions: Set<String> = ["mp3", "m4a", "aac", "wav", "aif", "aiff", "aifc", "flac"]
    static let types = extensions.sorted().compactMap { UTType(filenameExtension: $0) }

    var title: String?
    var artist: String?
    var album: String?
    var albumArtist: String?
    var trackNumber: Int?
    var tagsFailed = false
    let duration: Double
    let contentHash: String
    let size: Int

    static func isSupported(_ url: URL) -> Bool { extensions.contains(url.pathExtension.lowercased()) }

    static func read(at url: URL) async throws -> AudioFile {
        let audio = try AVAudioFile(forReading: url)
        let rate = audio.processingFormat.sampleRate
        guard audio.length > 0, rate > 0, let size = Self.size(of: url) else { throw CocoaError(.fileReadCorruptFile) }
        var file = AudioFile(duration: Double(audio.length) / rate, contentHash: try await hash(of: url), size: size)
        do {
            let (common, all) = try await AVURLAsset(url: url).load(.commonMetadata, .metadata)
            file.title = try await text(.commonIdentifierTitle, in: common)
            file.artist = try await text(.commonIdentifierArtist, in: common)
            file.album = try await text(.commonIdentifierAlbumName, in: all)
            file.albumArtist = try await text(.id3MetadataBand, in: all)
            if file.albumArtist == nil { file.albumArtist = try await text(.iTunesMetadataAlbumArtist, in: all) }
            file.trackNumber = try await trackNumber(in: all)
        } catch {
            file.tagsFailed = true
        }
        if file.title == nil || file.artist == nil || file.album == nil || file.trackNumber == nil {
            let info = infoDictionary(at: url)
            file.title = file.title ?? info[kAFInfoDictionary_Title]
            file.artist = file.artist ?? info[kAFInfoDictionary_Artist]
            file.album = file.album ?? info[kAFInfoDictionary_Album]
            file.trackNumber = file.trackNumber ?? info[kAFInfoDictionary_TrackNumber].flatMap(trackNumber(from:))
        }
        return file
    }

    static func hash(of url: URL) async throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try autoreleasepool(invoking: { try handle.read(upToCount: 1 << 20) }), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func sizes(of urls: [URL]) async -> [Int?] { urls.map { size(of: $0) } }

    private static func size(of url: URL) -> Int? {
        (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
    }

    // MARK: Tags

    /// "3" and "3/12" are both the third track.
    static func trackNumber(from text: String) -> Int? {
        let digits = text.trimmingCharacters(in: .whitespaces).prefix { ("0"..."9").contains($0) }
        guard let number = Int(digits), number > 0 else { return nil }
        return number
    }

    private static func text(_ identifier: AVMetadataIdentifier, in items: [AVMetadataItem]) async throws -> String? {
        guard let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: identifier).first,
              let value = try await item.load(.stringValue) else { return nil }
        return cleaned(value)
    }

    private static func cleaned(_ value: String) -> String? {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private static func trackNumber(in items: [AVMetadataItem]) async throws -> Int? {
        if let place = try await text(.id3MetadataTrackNumber, in: items) { return trackNumber(from: place) }
        guard let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .iTunesMetadataTrackNumber).first,
              let data = try await item.load(.dataValue) else { return nil }
        // Two reserved bytes, then the number and the total.
        let bytes = [UInt8](data)
        guard bytes.count >= 4 else { return nil }
        let number = Int(bytes[2]) << 8 | Int(bytes[3])
        return number > 0 ? number : nil
    }

    /// AudioToolbox reads the tags of formats that AVFoundation does not describe, such as FLAC.
    private static func infoDictionary(at url: URL) -> [String: String] {
        var opened: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &opened) == noErr, let file = opened else { return [:] }
        defer { AudioFileClose(file) }
        var size = UInt32(MemoryLayout<Unmanaged<CFDictionary>?>.size)
        var info: Unmanaged<CFDictionary>?
        guard AudioFileGetProperty(file, kAudioFilePropertyInfoDictionary, &size, &info) == noErr,
              let values = info?.takeRetainedValue() as NSDictionary? as? [String: Any] else { return [:] }
        return values.compactMapValues { ($0 as? String).flatMap(cleaned) }
    }
}
