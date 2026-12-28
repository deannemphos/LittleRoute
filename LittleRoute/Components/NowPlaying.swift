import SwiftUI

struct NowPlaying: View {
    let audio: AudioPlayerManager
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
            PlaybackProgress(audio: audio)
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
    @State private var dragged: TimeInterval?

    var body: some View {
        let time = dragged ?? min(audio.currentTime, audio.songLength)
        VStack(spacing: 0) {
            Scrubber(time: time, duration: audio.songLength, dragged: $dragged, onSeek: audio.seek)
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
        .onChange(of: audio.currentSong?.songName) { dragged = nil }
    }

    static func clock(_ time: TimeInterval) -> String {
        Duration.seconds(max(0, time).rounded()).formatted(.time(pattern: .minuteSecond))
    }
}

/// A thin bar that fills from the left, with a round thumb. Tap or drag anywhere on it to seek.
private struct Scrubber: View {
    let time: TimeInterval
    let duration: TimeInterval
    @Binding var dragged: TimeInterval?
    let onSeek: (TimeInterval) -> Void

    private static let track: CGFloat = 4
    private static let thumb: CGFloat = 12
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.effectsEnabled) private var effectsEnabled

    var body: some View {
        GeometryReader { proxy in
            let travel = max(1, proxy.size.width - Self.thumb)
            let x = duration > 0 ? travel * min(1, max(0, time / duration)) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(palette.sub.opacity(0.35)).frame(height: Self.track)
                Capsule().fill(palette.ink).frame(width: x + Self.thumb / 2, height: Self.track)
                Circle().fill(palette.accent)
                    .frame(width: Self.thumb, height: Self.thumb)
                    .scaleEffect(dragged == nil ? 1 : 1.5)
                    .animation(reduceMotion ? nil : Motion.swell, value: dragged == nil)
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

    private var glides: Bool { dragged == nil && !reduceMotion && effectsEnabled }

    private func drag(over travel: CGFloat) -> some Gesture {
        func target(_ value: DragGesture.Value) -> TimeInterval {
            duration * min(1, max(0, (value.location.x - Self.thumb / 2) / travel))
        }
        return DragGesture(minimumDistance: 0)
            .onChanged { dragged = target($0) }
            .onEnded {
                onSeek(target($0))
                dragged = nil
            }
    }
}
