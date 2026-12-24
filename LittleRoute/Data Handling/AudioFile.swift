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

    /// Genre and beats per minute. Neither is stored with the song.
    static func style(at url: URL) async -> (genre: String?, tempo: Double?) {
        var genre: String?
        var tempo: Double?
        if let items = try? await AVURLAsset(url: url).load(.metadata) {
            genre = (try? await text(.id3MetadataContentType, in: items)).flatMap(Self.genre(from:))
            if genre == nil { genre = try? await text(.iTunesMetadataUserGenre, in: items) }
            if genre == nil, let code = try? await number(.iTunesMetadataPredefinedGenre, in: items) {
                genre = genreName(code - 1)
            }
            tempo = (try? await text(.id3MetadataBeatsPerMinute, in: items)).flatMap(Self.tempo(from:))
            if tempo == nil, let beats = try? await number(.iTunesMetadataBeatsPerMin, in: items) {
                tempo = Self.tempo(from: String(beats))
            }
        }
        if genre == nil || tempo == nil {
            let info = infoDictionary(at: url)
            genre = genre ?? info[kAFInfoDictionary_Genre].flatMap(Self.genre(from:))
            tempo = tempo ?? info[kAFInfoDictionary_Tempo].flatMap(Self.tempo(from:))
        }
        return (genre, tempo)
    }

    static func tempo(from text: String) -> Double? {
        let number = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard let tempo = Double(number), (40...250).contains(tempo) else { return nil }
        return tempo
    }

    /// "17", "(17)" and "(17)Rock" are all Rock. ID3v2.4 separates several genres with a null.
    static func genre(from text: String) -> String? {
        var names: [String] = []
        for part in text.components(separatedBy: "\0") {
            var rest = part.trimmingCharacters(in: .whitespacesAndNewlines)
            while rest.hasPrefix("("), let end = rest.firstIndex(of: ")"),
                  let name = Int(rest[rest.index(after: rest.startIndex)..<end]).flatMap(genreName) {
                names.append(name)
                rest = rest[rest.index(after: end)...].trimmingCharacters(in: .whitespaces)
            }
            if let number = Int(rest) {
                if let name = genreName(number) { names.append(name) }
            } else if !rest.isEmpty {
                names.append(rest.hasPrefix("((") ? String(rest.dropFirst()) : rest)
            }
        }
        var seen: Set<String> = []
        names = names.filter { seen.insert($0).inserted }
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }

    private static func genreName(_ number: Int) -> String? {
        genreNames.indices.contains(number) ? genreNames[number] : nil
    }

    /// The numbered genres of ID3, in order.
    private static let genreNames = """
        Blues|Classic Rock|Country|Dance|Disco|Funk|Grunge|Hip-Hop|Jazz|Metal|New Age|Oldies|Other|Pop|R&B|Rap|\
        Reggae|Rock|Techno|Industrial|Alternative|Ska|Death Metal|Pranks|Soundtrack|Euro-Techno|Ambient|Trip-Hop|\
        Vocal|Jazz+Funk|Fusion|Trance|Classical|Instrumental|Acid|House|Game|Sound Clip|Gospel|Noise|\
        Alternative Rock|Bass|Soul|Punk|Space|Meditative|Instrumental Pop|Instrumental Rock|Ethnic|Gothic|\
        Darkwave|Techno-Industrial|Electronic|Pop-Folk|Eurodance|Dream|Southern Rock|Comedy|Cult|Gangsta|Top 40|\
        Christian Rap|Pop/Funk|Jungle|Native American|Cabaret|New Wave|Psychedelic|Rave|Showtunes|Trailer|Lo-Fi|\
        Tribal|Acid Punk|Acid Jazz|Polka|Retro|Musical|Rock & Roll|Hard Rock|Folk|Folk-Rock|National Folk|Swing|\
        Fast Fusion|Bebop|Latin|Revival|Celtic|Bluegrass|Avantgarde|Gothic Rock|Progressive Rock|\
        Psychedelic Rock|Symphonic Rock|Slow Rock|Big Band|Chorus|Easy Listening|Acoustic|Humour|Speech|Chanson|\
        Opera|Chamber Music|Sonata|Symphony|Booty Bass|Primus|Porn Groove|Satire|Slow Jam|Club|Tango|Samba|\
        Folklore|Ballad|Power Ballad|Rhythmic Soul|Freestyle|Duet|Punk Rock|Drum Solo|A Cappella|Euro-House|\
        Dance Hall
        """.components(separatedBy: "|")

    private static func number(_ identifier: AVMetadataIdentifier, in items: [AVMetadataItem]) async throws -> Int? {
        guard let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: identifier).first else { return nil }
        if let number = try await item.load(.numberValue) { return number.intValue }
        guard let data = try await item.load(.dataValue), (1...4).contains(data.count) else { return nil }
        return data.reduce(0) { $0 << 8 | Int($1) }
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
