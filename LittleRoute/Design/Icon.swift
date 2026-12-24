import SwiftUI

/// A control icon. It rests still; each change of `trigger` plays its one move.
struct Icon: View {
    enum Name: String, CaseIterable {
        case add, back, check, clear, close, contexts, down, earbuds, filter, grip, library, locate, lock, pause, play
        case queue, `repeat`, repeatOne, replace, rewind, search, select, settings, shuffle, skip, speaker, suggest, up
    }

    let name: Name
    let size: CGFloat
    let trigger: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.effectsEnabled) private var effectsEnabled

    init(_ name: Name, size: CGFloat = 24, trigger: Int = 0) {
        self.name = name
        self.size = size
        self.trigger = trigger
    }

    var body: some View {
        ZStack {
            ForEach(Array(name.layers.enumerated()), id: \.offset) { index, move in
                let asset = name.layers.count == 1 ? "icon-\(name.rawValue)" : "icon-\(name.rawValue)-\(index)"
                layer(asset, move: move)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func layer(_ asset: String, move: IconMove) -> some View {
        Image(asset).renderingMode(.template).resizable()
            .keyframeAnimator(initialValue: 0.0, trigger: reduceMotion || !effectsEnabled ? 0 : trigger) { view, amount in
                view.scaleEffect(x: 1 + (move.scaleX - 1) * amount, y: 1 + (move.scaleY - 1) * amount,
                                 anchor: move.anchor)
                    .rotationEffect(.degrees(move.angle * amount), anchor: move.anchor)
                    .offset(x: move.x * amount * size / 24, y: move.y * amount * size / 24)
            } keyframes: { _ in
                KeyframeTrack {
                    if move.startsDisplaced {
                        MoveKeyframe(1)
                        // A zero-length keyframe divides by zero and the icon vanishes.
                        LinearKeyframe(1, duration: max(0.01, move.delay))
                        CubicKeyframe(0, duration: 0.42)
                    } else {
                        CubicKeyframe(1, duration: 0.42 * 0.45)
                        CubicKeyframe(0, duration: 0.42 * 0.55)
                    }
                }
            }
    }
}

private struct IconMove {
    var x: CGFloat = 0
    var y: CGFloat = 0
    var angle: Double = 0
    var scaleX: CGFloat = 1
    var scaleY: CGFloat = 1
    var anchor = UnitPoint.center
    var startsDisplaced = false
    var delay: TimeInterval = 0

    static let still = IconMove()
    static let press = IconMove(scaleX: 0.8, scaleY: 0.8)
    static let left = IconMove(x: -5)
    static let right = IconMove(x: 5)
    static let quarterTurn = IconMove(angle: -90, startsDisplaced: true)
    static let halfTurn = IconMove(angle: -180, startsDisplaced: true)

    static func write(center: CGFloat, delay: TimeInterval) -> IconMove {
        IconMove(scaleX: 0.2, anchor: UnitPoint(x: center / 24, y: 0.5), startsDisplaced: true, delay: delay)
    }
}

private extension Icon.Name {
    /// One move per layer of the artwork.
    var layers: [IconMove] {
        switch self {
        case .shuffle: [IconMove(y: 3), IconMove(y: -3)]
        case .library: [.still, .still, IconMove(angle: 17, anchor: UnitPoint(x: 18.8 / 24, y: 20 / 24))]
        case .queue: [.write(center: 12, delay: 0), .write(center: 8.5, delay: 0.06),
                      .write(center: 6, delay: 0.12), .write(center: 19, delay: 0)]
        case .settings: [.right, .left]
        case .repeat, .repeatOne: [.halfTurn]
        case .skip: [.right]
        case .rewind, .back: [.left]
        case .add, .close: [.quarterTurn]
        case .clear, .filter, .play, .pause, .lock, .search, .select, .contexts, .suggest: [.press]
        case .check, .grip, .down, .up, .earbuds, .speaker, .replace, .locate: [.still]
        }
    }
}

struct ContextIcon: View {
    let context: MusicContext
    var size: CGFloat = 32

    var body: some View {
        Image("context-\(context.storageKey)").renderingMode(.template).resizable()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
