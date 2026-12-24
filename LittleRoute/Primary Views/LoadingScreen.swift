import SwiftUI

/// Context icons dancing on a blank screen when the first screen keeps you waiting.
struct LoadingScreen: View {
    static let patience: TimeInterval = 0.3
    static let hop: TimeInterval = 0.4
    static let mostHops = 20

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.effectsEnabled) private var effectsEnabled
    @State private var contexts = MusicContext.allCases.shuffled()
    @State private var started = Date.now

    var body: some View {
        TimelineView(.animation(paused: reduceMotion || !effectsEnabled)) { timeline in
            dancer(at: reduceMotion || !effectsEnabled ? 0.5 : max(0, timeline.date.timeIntervalSince(started)) / Self.hop)
        }
        .foregroundStyle(Palette.paper.ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.paper.ground.ignoresSafeArea())
        .contentShape(Rectangle())
        .accessibilityElement()
        .accessibilityLabel("Loading")
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier("loadingScreen")
    }

    /// Each hop crosses to the other side. The icon changes on landing, at its flattest.
    private func dancer(at beat: Double) -> some View {
        let index = Int(beat)
        let phase = beat - Double(index)
        let height = 4 * phase * (1 - phase)
        let squash = max(0, 1 - min(phase, 1 - phase) / 0.15)
        return ContextIcon(context: contexts[index % contexts.count], size: 72)
            .scaleEffect(x: 1 + 0.18 * squash, y: 1 - 0.22 * squash, anchor: .bottom)
            .rotationEffect(.degrees((index.isMultiple(of: 2) ? 12 : -12) * height))
            .offset(x: -24 * cos(.pi * beat), y: -56 * height)
    }
}
