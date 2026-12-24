import AVFoundation
import ImageIO
import MediaPlayer
import UIKit
import os

/// Album art read from the audio file, and the placeholder covers for songs without any.
enum CoverArt {
    private static let placeholders = ["ferry", "gravel", "harbor", "nightbus", "orchard",
                                       "peach", "postcard", "static", "sundial", "tidewater"]

    /// The asset name of a song's placeholder.
    static func placeholder(for songName: String) -> String {
        #if DEBUG
        if let cover = SampleLibrary.cover(for: songName) { return "cover-\(cover)" }
        #endif
        let seed = songName.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) % 997 }
        return "cover-\(placeholders[seed % placeholders.count])"
    }

    static func nowPlaying(songName: String, url: URL?) async -> UIImage? {
        await embedded(at: url, maxPixelSize: 1_024) ?? UIImage(named: placeholder(for: songName))
    }

    // The system calls the handler on its own queue, so it must not be formed on the main actor.
    static func mediaArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    static func embedded(at url: URL?, maxPixelSize: Int, cache: ArtworkCache = .shared) async -> UIImage? {
        guard let url, let key = ArtworkCache.Key(url: url, pixels: maxPixelSize) else { return nil }
        if let entry = cache.entry(for: key) { return entry.image }
        do {
            let metadata = try await AVURLAsset(url: url).load(.metadata)
            try Task.checkCancellation()
            let items = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .commonIdentifierArtwork)
            guard let item = items.first, let data = try await item.load(.dataValue) else {
                cache.store(nil, for: key)
                return nil
            }
            try Task.checkCancellation()
            guard let image = downsample(data, maxPixelSize: maxPixelSize) else { return nil }
            cache.store(image, for: key)
            return image
        } catch {
            if !(error is CancellationError) { Log.playback.debug("Artwork unavailable; using a placeholder cover") }
            return nil
        }
    }

    static func forget(_ fileName: String) { ArtworkCache.shared.forget(fileName) }

    private static func downsample(_ data: Data, maxPixelSize: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary),
              !Task.isCancelled else { return nil }
        return UIImage(cgImage: image)
    }
}
