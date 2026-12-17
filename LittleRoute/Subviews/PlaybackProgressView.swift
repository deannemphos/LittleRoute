import SwiftUI

struct PlaybackProgressView: View {
    let audioManager: AudioPlayerManager
    var theme: AppTheme = .defaultTheme
    @State private var isSeeking = false
    @State private var proposedTime: TimeInterval = 0

    var body: some View {
        let position = Binding(
            get: { isSeeking ? proposedTime : min(audioManager.currentTime, max(0.1, audioManager.songLength)) },
            set: { proposedTime = $0 }
        )
        let range = 0...max(0.1, audioManager.songLength)
        VStack(spacing: 2) {
            Group {
                if theme == .rally {
                    RallyScrubber(value: position, range: range, onEditingChanged: editingChanged)
                } else {
                    Slider(value: position, in: range, onEditingChanged: editingChanged)
                }
            }
            .disabled(audioManager.songLength <= 0)
            .accessibilityLabel("Playback position")
            .accessibilityIdentifier("playbackPosition")
            HStack {
                Text(Duration.seconds(isSeeking ? proposedTime : audioManager.currentTime).formatted(.time(pattern: .minuteSecond)))
                Spacer()
                Text(Duration.seconds(audioManager.songLength).formatted(.time(pattern: .minuteSecond)))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(theme == .rally ? Rally.inkSoft : .primary)
        }
        .padding(.top, 12)
        .onChange(of: audioManager.currentSong?.songName) { _, _ in isSeeking = false }
    }

    private func editingChanged(_ editing: Bool) {
        if editing { proposedTime = audioManager.currentTime }
        else { audioManager.seek(to: proposedTime) }
        isSeeking = editing
    }
}

private struct RallyScrubber: View {
    @Binding var value: TimeInterval
    let range: ClosedRange<TimeInterval>
    let onEditingChanged: (Bool) -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isDragging = false

    private var fraction: CGFloat {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        return CGFloat(min(1, max(0, (value - range.lowerBound) / span)))
    }

    var body: some View {
        GeometryReader { proxy in
            let thumb: CGFloat = 24
            let usable = max(1, proxy.size.width - thumb)
            ZStack(alignment: .leading) {
                Capsule().fill(Rally.card)
                    .frame(height: 10)
                Capsule().fill(Rally.liveryStripe)
                    .frame(width: thumb / 2 + usable * fraction, height: 10)
                Capsule().strokeBorder(Rally.ink, lineWidth: 2)
                    .frame(height: 10)
                RallyStar()
                    .fill(Rally.marigold)
                    .overlay(RallyStar().stroke(Rally.printInk, lineWidth: 2))
                    .frame(width: thumb, height: thumb)
                    .scaleEffect(isDragging ? 1.25 : 1)
                    .offset(x: usable * fraction)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard isEnabled else { return }
                        if !isDragging {
                            isDragging = true
                            onEditingChanged(true)
                        }
                        value = position(at: drag.location.x - thumb / 2, usable: usable)
                    }
                    .onEnded { drag in
                        guard isDragging else { return }
                        value = position(at: drag.location.x - thumb / 2, usable: usable)
                        isDragging = false
                        onEditingChanged(false)
                    }
            )
        }
        .frame(height: 44)
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityRepresentation {
            Slider(value: $value, in: range, onEditingChanged: onEditingChanged)
        }
    }

    private func position(at x: CGFloat, usable: CGFloat) -> TimeInterval {
        let clamped = Double(min(1, max(0, x / usable)))
        return range.lowerBound + clamped * (range.upperBound - range.lowerBound)
    }
}
