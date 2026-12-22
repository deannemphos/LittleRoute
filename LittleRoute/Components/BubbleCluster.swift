import SwiftUI
import UIKit

/// A song being carried to a bubble. Only the ghost and the bubbles observe its position.
@MainActor
@Observable
final class SongDrag {
    static let space = NamedCoordinateSpace.named("library")

    private(set) var song: Song?
    private(set) var location = CGPoint.zero
    private(set) var over: MusicContext?
    private(set) var popped: MusicContext?
    @ObservationIgnored var bubbles: [BubblePacking.Bubble] = []
    @ObservationIgnored var clusterOrigin = CGPoint.zero
    @ObservationIgnored private var settle: Task<Void, Never>?

    func lift(_ song: Song, at point: CGPoint) {
        self.song = song
        location = point
        over = nil
    }

    func move(to point: CGPoint) {
        guard song != nil else { return }
        location = point
        let local = CGPoint(x: point.x - clusterOrigin.x, y: point.y - clusterOrigin.y)
        let hit = bubbles.first { hypot($0.center.x - local.x, $0.center.y - local.y) <= $0.radius }?.context
        if hit != over { over = hit }
    }

    func cancel() {
        song = nil
        over = nil
    }

    /// The song and the bubble it was let go over, if any.
    func drop() -> (song: Song, context: MusicContext)? {
        defer { cancel() }
        guard let song, let over else { return nil }
        return (song, over)
    }

    func pop(_ context: MusicContext) {
        popped = context
        settle?.cancel()
        settle = Task {
            do { try await Task.sleep(for: .milliseconds(420)) } catch { return }
            popped = nil
        }
    }
}

/// Hold for 220ms to lift, then drag. UIKit's recognizer leaves scrolling alone until it fires.
struct HoldToDrag: UIGestureRecognizerRepresentable {
    let song: Song
    let drag: SongDrag
    let isEnabled: Bool
    let onDrop: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = 0.22
        recognizer.delegate = context.coordinator
        recognizer.isEnabled = isEnabled
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        let point = context.converter.location(in: SongDrag.space)
        switch recognizer.state {
        case .began: drag.lift(song, at: point)
        case .changed: drag.move(to: point)
        case .ended:
            drag.move(to: point)
            onDrop()
        default: drag.cancel()
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        // The long-press menu listens to the same touch; scrolling must not.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            !(other is UIPanGestureRecognizer)
        }
    }
}

struct BubbleCluster: View {
    let counts: [MusicContext: Int]
    let drag: SongDrag
    let onOpen: (MusicContext, CGPoint, CGFloat) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.effectsEnabled) private var effectsEnabled
    @State private var bubbles: [BubblePacking.Bubble] = []

    private struct Packing: Equatable {
        let counts: [MusicContext: Int]
        let size: CGSize
    }

    var body: some View {
        let animates = !reduceMotion && effectsEnabled
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                Color.clear
                ForEach(bubbles, id: \.context) { bubble in
                    DropBubble(bubble: bubble, count: counts[bubble.context] ?? 0, drag: drag) {
                        let origin = drag.clusterOrigin
                        onOpen(bubble.context, CGPoint(x: origin.x + bubble.center.x, y: origin.y + bubble.center.y),
                               bubble.radius)
                    }
                    .position(bubble.center)
                }
            }
            .onChange(of: Packing(counts: counts, size: proxy.size), initial: true) { old, new in
                let packed = BubblePacking.pack(new.counts, in: new.size)
                drag.bubbles = packed
                withAnimation(animates && !bubbles.isEmpty && old.size == new.size ? Motion.slide : nil) {
                    bubbles = packed
                }
            }
            .onChange(of: proxy.frame(in: SongDrag.space).origin, initial: true) { _, origin in
                drag.clusterOrigin = origin
            }
        }
    }
}

private struct DropBubble: View {
    let bubble: BubblePacking.Bubble
    let count: Int
    let drag: SongDrag
    let onOpen: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.effectsEnabled) private var effectsEnabled

    var body: some View {
        let isOver = drag.over == bubble.context
        let isPopped = drag.popped == bubble.context
        let animates = !reduceMotion && effectsEnabled
        Button(action: onOpen) {
            ContextBubble(context: bubble.context, size: bubble.radius * 2)
        }
        .buttonStyle(PlayerButtonStyle())
        .scaleEffect(animates ? (isPopped ? 1.22 : (isOver ? 1.16 : 1)) : 1)
        .animation(animates ? Motion.swell : nil, value: isOver)
        .animation(animates ? Motion.swell : nil, value: isPopped)
        .opacity(isOver && !animates ? 0.6 : 1)
        .zIndex(isOver ? 1 : 0)
        .sensoryFeedback(.selection, trigger: isOver) { _, over in over }
        .sensoryFeedback(.success, trigger: isPopped) { _, popped in popped }
        .accessibilityLabel(bubble.context.displayName)
        .accessibilityValue(count == 1 ? "1 song" : "\(count) songs")
        .accessibilityIdentifier("contextBubble.\(bubble.context.storageKey)")
    }
}

/// The cover under the finger. It shrinks over a bubble.
struct DragGhost: View {
    let drag: SongDrag
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let song = drag.song {
            Cover(song: song, size: 64)
                .shadow(color: .black.opacity(0.4), radius: 10, y: 10)
                .rotationEffect(.degrees(drag.over == nil ? -8 : 0))
                .scaleEffect(drag.over == nil ? 1.05 : 0.55)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: drag.over)
                .position(drag.location)
                .allowsHitTesting(false)
        }
    }
}
