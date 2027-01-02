import SwiftUI

/// The place a finger is holding on the track, or nil when the song runs by itself.
@Observable
final class Scrub {
    var time: TimeInterval?

    static func progress(_ time: TimeInterval, of duration: TimeInterval) -> Double {
        duration > 0 ? min(1, max(0, time / duration)) : 0
    }
}

struct NowPlaying: View {
    let audio: AudioPlayerManager
    let scrub: Scrub
    let title: String
    let artist: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 0) {
            if typeSize.isAccessibilitySize {
                names.lineLimit(2)
                HStack(spacing: Space.xl) { shuffle; loop }
            } else {
                HStack(spacing: 0) { shuffle; names.lineLimit(1); loop }
                    .padding(.horizontal, -Space.gutter)
            }
            PlaybackProgress(audio: audio, scrub: scrub)
        }
    }

    private var names: some View {
        VStack(spacing: 0) {
            Text(title).type(.heading).accessibilityAddTraits(.isHeader)
            Text(artist).type(.sub).modifier(SubInk())
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    private var shuffle: some View {
        IconButton(icon: .shuffle, label: "Shuffle", isOn: audio.isShuffled, action: audio.toggleShuffle)
            .sensoryFeedback(.selection, trigger: audio.isShuffled)
    }

    private var loop: some View {
        let mode = audio.repeatMode
        return IconButton(icon: mode == .one ? .repeatOne : .repeat, label: mode == .one ? "Repeat one" : (mode == .all ? "Repeat all" : "Repeat"), isOn: mode != .off,
                          action: audio.cycleRepeatMode)
            .sensoryFeedback(.selection, trigger: mode)
    }
}

struct SubInk: ViewModifier {
    @Environment(\.palette) private var palette
    func body(content: Content) -> some View { content.foregroundStyle(palette.sub) }
}

private struct PlaybackProgress: View {
    let audio: AudioPlayerManager
    let scrub: Scrub

    var body: some View {
        let time = scrub.time ?? min(audio.currentTime, audio.songLength)
        VStack(spacing: 0) {
            Scrubber(time: time, duration: audio.songLength, isPlaying: !audio.isPaused, scrub: scrub, onSeek: audio.seek)
                .disabled(audio.songLength <= 0)
            HStack(alignment: .top, spacing: Space.s) {
                Text(Self.clock(time)).type(.time).fixedSize()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)
                DeviceButton().layoutPriority(1)
                Text("-" + Self.clock(audio.songLength - time)).type(.time).fixedSize()
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: Size.hit)
        }
        .onChange(of: audio.currentSong?.songName) { scrub.time = nil }
    }

    static func clock(_ time: TimeInterval) -> String {
        Duration.seconds(max(0, time).rounded()).formatted(.time(pattern: .minuteSecond))
    }
}

/// An outline around the scrubber's thumb that grows by up to a fifth with the music.
struct PulseRing: View {
    static let key = "pulsesWithMusic"
    static let growth = 0.2

    let isPlaying: Bool
    let size: CGFloat
    private let graph = AudioGraph.shared
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.effectsEnabled) private var effectsEnabled
    @Environment(\.scenePhase) private var scenePhase

    init(isPlaying: Bool, size: CGFloat) {
        self.isPlaying = isPlaying
        self.size = size
    }

    private var pulses: Bool { isPlaying && !reduceMotion && effectsEnabled && scenePhase == .active }

    var body: some View {
        Circle().strokeBorder(palette.accent, lineWidth: 2)
            .frame(width: size, height: size)
            .scaleEffect(1 + Self.growth * graph.level)
            .animation(reduceMotion ? nil : .linear(duration: 0.08), value: graph.level)
            .onAppear { graph.isMetering = pulses }
            .onChange(of: pulses) { graph.isMetering = pulses }
            .onDisappear { graph.isMetering = false }
    }
}

/// A thin bar that fills from the left, with a round thumb. Tap or drag anywhere on it to seek.
private struct Scrubber: View {
    let time: TimeInterval
    let duration: TimeInterval
    let isPlaying: Bool
    let scrub: Scrub
    let onSeek: (TimeInterval) -> Void

    private static let track: CGFloat = 4
    private static let thumb: CGFloat = 12
    private static let ring: CGFloat = 20
    @AppStorage(PulseRing.key) private var pulsesWithMusic = true
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.effectsEnabled) private var effectsEnabled

    var body: some View {
        GeometryReader { proxy in
            let travel = max(1, proxy.size.width - Self.thumb)
            let x = travel * Scrub.progress(time, of: duration)
            ZStack(alignment: .leading) {
                Capsule().fill(palette.sub.opacity(0.35)).frame(height: Self.track)
                Capsule().fill(palette.ink).frame(width: x + Self.thumb / 2, height: Self.track)
                Circle().fill(palette.accent)
                    .frame(width: Self.thumb, height: Self.thumb)
                    .overlay { if pulsesWithMusic { PulseRing(isPlaying: isPlaying, size: Self.ring) } }
                    .scaleEffect(scrub.time == nil ? 1 : 1.5)
                    .animation(reduceMotion ? nil : Motion.swell, value: scrub.time == nil)
                    .offset(x: x)
            }
            .animation(glides ? .linear(duration: 0.5) : nil, value: time)
            .frame(height: Size.scrubber)
            // Taller below than above, so it stays off the shuffle and repeat buttons.
            .frame(height: Size.hit, alignment: .top)
            .contentShape(Rectangle())
            .gesture(drag(over: travel))
        }
        .frame(height: Size.scrubber)
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityValue("\(PlaybackProgress.clock(time)) of \(PlaybackProgress.clock(duration))")
        .accessibilityIdentifier("playbackPosition")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onSeek(time + 15)
            case .decrement: onSeek(time - 15)
            @unknown default: break
            }
        }
    }

    private var glides: Bool { scrub.time == nil && !reduceMotion && effectsEnabled }

    private func drag(over travel: CGFloat) -> some Gesture {
        func target(_ value: DragGesture.Value) -> TimeInterval {
            duration * min(1, max(0, (value.location.x - Self.thumb / 2) / travel))
        }
        return DragGesture(minimumDistance: 0)
            .onChanged { scrub.time = target($0) }
            .onEnded {
                onSeek(target($0))
                scrub.time = nil
            }
    }
}
