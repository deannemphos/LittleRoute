//
//  SpinningAlbumView.swift
//  LittleRoute
//
//  The turning part of the record: album art (or a themed fallback disc)
//  clipped to the vinyl ring, with grooves. Pulls artwork from the mp3's
//  ID3 tags.
//

import SwiftUI
import AVFoundation
import ImageIO
import SwiftData
import UIKit
import os

struct Annulus: Shape {
    var holeRatio: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path(ellipseIn: rect)
        guard holeRatio > 0 else { return path }
        let inset = rect.width * (1 - holeRatio) / 2
        path.addEllipse(in: rect.insetBy(dx: inset, dy: inset))
        return path
    }
}

struct SpinningAlbumView<Fallback: View>: View {
    let audioManager: AudioPlayerManager
    let diameter: CGFloat
    var holeRatio: CGFloat = 0
    var grooveColor: Color = .clear
    @ViewBuilder var fallback: Fallback

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.effectsEnabled) private var effectsEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    @State private var artwork: LoadedArtwork?
    @State private var isVisible = false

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
        guard let song = audioManager.currentSong,
              diameter.isFinite, displayScale.isFinite,
              diameter > 0, displayScale > 0 else { return nil }
        return ArtworkRequest(
            songID: song.persistentModelID,
            fileName: song.songName,
            isImported: song.isImported,
            maxPixelSize: Int(min(4096, (diameter * displayScale).rounded(.up)))
        )
    }

    @State private var restAngle: Double = 0.0
    @State private var isSpinning = false
    @State private var runStartedAt: Date?

    private let secondsPerRevolution = 20.0

    private var shouldSpin: Bool {
        effectsEnabled && isVisible && scenePhase == .active && !reduceMotion
            && !audioManager.isPaused && audioManager.currentSong != nil
    }

    var body: some View {
        let request = artworkRequest
        ZStack {
            Group {
                if let artwork, artwork.request == request {
                    Image(uiImage: artwork.image)
                        .resizable()
                        .scaledToFill()
                } else {
                    fallback
                }
            }
            .frame(width: diameter, height: diameter)

            Canvas { context, size in
                let rings = 14
                let outer = size.width / 2
                let inner = outer * holeRatio
                for ring in 1..<rings {
                    let radius = inner + (outer - inner) * CGFloat(ring) / CGFloat(rings)
                    let groove = CGRect(x: size.width / 2 - radius, y: size.height / 2 - radius,
                                        width: radius * 2, height: radius * 2)
                    context.stroke(Path(ellipseIn: groove), with: .color(grooveColor),
                                   lineWidth: ring.isMultiple(of: 3) ? 1.2 : 0.6)
                }
            }
            .frame(width: diameter, height: diameter)
        }
        .clipShape(Annulus(holeRatio: holeRatio), style: FillStyle(eoFill: true))
        .rotationEffect(.degrees(restAngle + (isSpinning ? 360.0 : 0.0)))
        .accessibilityHidden(true)
        .onAppear { isVisible = true }
        .onScrollVisibilityChange(threshold: 0.1) { isVisible = $0 }
        .onChange(of: shouldSpin) { _, spin in
            if spin { startSpin() } else { stopSpin() }
        }
        .onDisappear {
            isVisible = false
            stopSpin()
        }
        .task(id: request) { await loadArtwork(for: request) }
    }

    private func startSpin() {
        guard runStartedAt == nil else { return } // already turning
        runStartedAt = .now
        withAnimation(.linear(duration: secondsPerRevolution).repeatForever(autoreverses: false)) {
            isSpinning = true
        }
    }

    private func stopSpin() {
        guard let startedAt = runStartedAt else { return } // already parked
        runStartedAt = nil

        // Preserve the angle across pauses without a per-frame timer.
        let spun = Date.now.timeIntervalSince(startedAt) * (360.0 / secondsPerRevolution)
        withAnimation(nil) {
            restAngle = (restAngle + spun).truncatingRemainder(dividingBy: 360.0)
            isSpinning = false
        }
    }

    @MainActor
    private func loadArtwork(for request: ArtworkRequest?) async {
        artwork = nil
        guard !Task.isCancelled, let request, request == artworkRequest,
              let song = audioManager.currentSong,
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
            Log.playback.debug("Artwork unavailable; using the themed disc")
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
