import SwiftUI
import AVFoundation
import ImageIO
import SwiftData
import UIKit
import os

struct AlbumArtwork: View {
    let song: Song?
    let size: CGFloat
    @Environment(\.displayScale) private var displayScale

    @State private var artwork: LoadedArtwork?

    private struct ArtworkRequest: Equatable {
        let songID: PersistentIdentifier
        let fileName: String
        let isImported: Bool
        let maxPixelSize: Int
    }

    private struct LoadedArtwork {
        let request: ArtworkRequest
        let image: UIImage
    }

    private var artworkRequest: ArtworkRequest? {
        guard let song, size.isFinite, size > 0 else { return nil }
        return ArtworkRequest(
            songID: song.persistentModelID,
            fileName: song.songName,
            isImported: song.isImported,
            maxPixelSize: Int(min(4096, (size * displayScale).rounded(.up)))
        )
    }

    var body: some View {
        let request = artworkRequest
        Group {
            if let artwork, artwork.request == request {
                Image(uiImage: artwork.image).resizable().scaledToFill()
            } else {
                routePrint
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: min(10, size * 0.09)))
        .accessibilityHidden(true)
        .task(id: request) { await loadArtwork(for: request) }
    }

    private var routePrint: some View {
        let seed = (song?.songName ?? "").utf8.reduce(0) { ($0 &* 31 &+ Int($1)) % 997 }
        let colors = [Palette.paper.ground, MusicContext.driving.palette.ground, Color.white,
                      MusicContext.traveling.palette.ground, MusicContext.gym.palette.ground]
        return Canvas { context, bounds in
            let side = bounds.width
            context.scaleBy(x: side, y: side)
            for index in -7...7 {
                let offset = CGFloat(index) * 0.082
                var path = Path()
                path.move(to: CGPoint(x: -0.1, y: 0.98 + offset))
                path.addCurve(to: CGPoint(x: 1.1, y: 0.02 + offset),
                              control1: CGPoint(x: 0.84, y: 0.94 + offset),
                              control2: CGPoint(x: 0.16, y: 0.06 + offset))
                context.stroke(path, with: .color(colors[(index + 10 + seed) % colors.count]), lineWidth: 0.046)
            }
        }
        .rotationEffect(.degrees(Double(seed % 4) * 90))
        .background(.black)
    }

    @MainActor
    private func loadArtwork(for request: ArtworkRequest?) async {
        artwork = nil
        guard !Task.isCancelled, let request, request == artworkRequest,
              let song,
              let url = AudioPlayerManager.url(for: song) else { return }

        let asset = AVURLAsset(url: url)
        do {
            let metadata = try await asset.load(.metadata)
            try Task.checkCancellation()
            let items = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .commonIdentifierArtwork)
            guard let item = items.first, let data = try await item.load(.dataValue) else { return }
            try Task.checkCancellation()

            let decoding = Task.detached(priority: .userInitiated) { [data, maxPixelSize = request.maxPixelSize] in
                Self.downsample(data, maxPixelSize: maxPixelSize)
            }
            let thumbnail = await withTaskCancellationHandler {
                await decoding.value
            } onCancel: {
                decoding.cancel()
            }
            guard !Task.isCancelled, request == artworkRequest, let thumbnail,
                  let image = UIImage(data: thumbnail) else { return }
            artwork = LoadedArtwork(request: request, image: image)
        } catch is CancellationError {
            return
        } catch {
            Log.playback.debug("Artwork unavailable; using route print")
        }
    }

    nonisolated private static func downsample(_ data: Data, maxPixelSize: Int) -> Data? {
        guard !Task.isCancelled,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary),
              !Task.isCancelled else { return nil }
        // Only a bounded encoded thumbnail crosses executors, not CF objects.
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination), !Task.isCancelled else { return nil }
        return output as Data
    }
}
