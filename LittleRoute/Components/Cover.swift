import SwiftUI
import UIKit

/// A round album cover, read from the audio file. Songs without one share the placeholder covers.
struct Cover: View {
    private let songName: String?
    private let fileName: String?
    private let isImported: Bool
    private let size: CGFloat
    private let spinning: Bool
    @Environment(\.displayScale) private var displayScale
    @Environment(\.palette) private var palette

    @State private var artwork: LoadedArtwork?

    private struct ArtworkRequest: Equatable {
        let fileName: String
        let isImported: Bool
        let maxPixelSize: Int
    }

    private struct LoadedArtwork {
        let request: ArtworkRequest
        let image: UIImage?
    }

    init(song: Song?, size: CGFloat, spinning: Bool = false) {
        self.init(songName: song?.songName, fileName: song?.audioFileName, isImported: song?.isImported ?? false,
                  size: size, spinning: spinning)
    }

    init(songName: String?, fileName: String?, isImported: Bool, size: CGFloat, spinning: Bool = false) {
        self.songName = songName
        self.fileName = fileName
        self.isImported = isImported
        self.size = size
        self.spinning = spinning
    }

    private var artworkRequest: ArtworkRequest? {
        guard let fileName, size.isFinite, size > 0 else { return nil }
        return ArtworkRequest(
            fileName: fileName,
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
                    Image(CoverArt.placeholder(for: songName ?? "")).resizable().scaledToFill()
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

    @MainActor
    private func loadArtwork(for request: ArtworkRequest?) async {
        guard let request, artwork?.request != request else { return }
        let url = AudioPlayerManager.url(fileName: request.fileName, imported: request.isImported)
        let image = await CoverArt.embedded(at: url, maxPixelSize: request.maxPixelSize)
        guard !Task.isCancelled, request == artworkRequest else { return }
        artwork = LoadedArtwork(request: request, image: image)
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
