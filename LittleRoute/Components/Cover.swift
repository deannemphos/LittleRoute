import SwiftUI
import AVFoundation
import ImageIO
import UIKit
import os

/// A round album cover, read from the MP3. Songs without one share the placeholder covers.
struct Cover: View {
    private let songName: String?
    private let isImported: Bool
    private let size: CGFloat
    private let spinning: Bool
    @Environment(\.displayScale) private var displayScale
    @Environment(\.palette) private var palette

    @State private var artwork: LoadedArtwork?

    private struct ArtworkRequest: Equatable {
        let songName: String
        let isImported: Bool
        let maxPixelSize: Int
    }

    private struct LoadedArtwork {
        let request: ArtworkRequest
        let image: UIImage?
    }

    private static let placeholders = ["ferry", "gravel", "harbor", "nightbus", "orchard",
                                       "peach", "postcard", "static", "sundial", "tidewater"]

    init(song: Song?, size: CGFloat, spinning: Bool = false) {
        self.init(songName: song?.songName, isImported: song?.isImported ?? false, size: size, spinning: spinning)
    }

    init(songName: String?, isImported: Bool, size: CGFloat, spinning: Bool = false) {
        self.songName = songName
        self.isImported = isImported
        self.size = size
        self.spinning = spinning
    }

    private var artworkRequest: ArtworkRequest? {
        guard let songName, size.isFinite, size > 0 else { return nil }
        return ArtworkRequest(
            songName: songName,
            isImported: isImported,
            maxPixelSize: Int(min(4096, (size * displayScale).rounded(.up)))
        )
    }

    var body: some View {
        let request = artworkRequest
        Group {
            if let artwork, artwork.request == request {
                if let image = artwork.image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image("cover-\(placeholder)").resizable().scaledToFill()
                }
            } else {
                palette.shade
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .modifier(Spin(active: spinning))
        .accessibilityHidden(true)
        .task(id: request) { await loadArtwork(for: request) }
    }

    private var placeholder: String {
        let name = songName ?? ""
        #if DEBUG
        if let cover = SampleLibrary.cover(for: name) { return cover }
        #endif
        let seed = name.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) % 997 }
        return Self.placeholders[seed % Self.placeholders.count]
    }

    @MainActor
    private func loadArtwork(for request: ArtworkRequest?) async {
        guard let request, artwork?.request != request else { return }
        let image = await Self.embeddedImage(for: request)
        guard !Task.isCancelled, request == artworkRequest else { return }
        artwork = LoadedArtwork(request: request, image: image)
    }

    @MainActor
    private static func embeddedImage(for request: ArtworkRequest) async -> UIImage? {
        guard let url = AudioPlayerManager.url(named: request.songName, imported: request.isImported) else { return nil }
        do {
            let metadata = try await AVURLAsset(url: url).load(.metadata)
            try Task.checkCancellation()
            let items = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .commonIdentifierArtwork)
            guard let item = items.first, let data = try await item.load(.dataValue) else { return nil }
            try Task.checkCancellation()
            let decoding = Task.detached(priority: .userInitiated) { [maxPixelSize = request.maxPixelSize] in
                downsample(data, maxPixelSize: maxPixelSize)
            }
            let thumbnail = await withTaskCancellationHandler {
                await decoding.value
            } onCancel: {
                decoding.cancel()
            }
            return thumbnail.flatMap(UIImage.init(data:))
        } catch {
            if !(error is CancellationError) { Log.playback.debug("Artwork unavailable; using a placeholder cover") }
            return nil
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

/// One turn in 14 seconds, holding its angle whenever it stops.
private struct Spin: ViewModifier {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.effectsEnabled) private var effectsEnabled
    @Environment(\.scenePhase) private var scenePhase
    @State private var restingAngle = 0.0
    @State private var started: Date?

    private var running: Bool { active && !reduceMotion && effectsEnabled && scenePhase == .active }

    func body(content: Content) -> some View {
        TimelineView(.animation(paused: !running)) { timeline in
            content.rotationEffect(.degrees(angle(at: timeline.date)))
        }
        .onChange(of: running, initial: true) { _, running in
            restingAngle = angle(at: .now)
            started = running ? .now : nil
        }
    }

    private func angle(at date: Date) -> Double {
        guard let started else { return restingAngle }
        return (restingAngle + max(0, date.timeIntervalSince(started)) / 14 * 360).truncatingRemainder(dividingBy: 360)
    }
}
