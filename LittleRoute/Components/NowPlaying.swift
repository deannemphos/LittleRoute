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
                .padding(.horizontal, -Space.margin)
                .disabled(audio.songLength <= 0)
            HStack(spacing: Space.s) {
                Text(Self.clock(time)).type(.time).fixedSize()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)
                DeviceButton().layoutPriority(1)
                Text(Self.clock(audio.songLength - time)).type(.time).fixedSize()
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

/// The playhead stays in the centre and the track slides under it.
private struct Scrubber: View {
    let time: TimeInterval
    let duration: TimeInterval
    @Binding var dragged: TimeInterval?
    let onSeek: (TimeInterval) -> Void

    private static let pointsPerSecond: CGFloat = 4
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.effectsEnabled) private var effectsEnabled
    @State private var dragStart: TimeInterval?

    var body: some View {
        let past = CGFloat(time) * Self.pointsPerSecond
        let ahead = CGFloat(max(0, duration - time)) * Self.pointsPerSecond
        Color.clear
            .overlay {
                ZStack {
                    Rectangle().fill(palette.sub.opacity(0.45))
                        .frame(width: past, height: 4).offset(x: -past / 2)
                    Rectangle().fill(palette.ink)
                        .frame(width: ahead, height: 6).offset(x: ahead / 2)
                }
                .animation(glides ? .linear(duration: 0.5) : nil, value: time)
                .fixedSize()
                .frame(width: 0)
            }
            .overlay { Rectangle().fill(palette.accent).frame(width: 5, height: 30) }
            .frame(height: Size.scrubber)
            .clipped()
            .contentShape(Rectangle().inset(by: (Size.scrubber - Size.hit) / 2))
            .gesture(drag)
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

    private var drag: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                let start = dragStart ?? time
                dragStart = start
                dragged = min(duration, max(0, start - value.translation.width / Self.pointsPerSecond))
            }
            .onEnded { _ in
                if let dragged { onSeek(dragged) }
                dragged = nil
                dragStart = nil
            }
    }
}
