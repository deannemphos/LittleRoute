import SwiftUI

struct PlaybackProgressView: View {
    let audioManager: AudioPlayerManager
    @State private var isSeeking = false
    @State private var proposedTime: TimeInterval = 0

    var body: some View {
        let position = Binding(
            get: { isSeeking ? proposedTime : min(audioManager.currentTime, max(0.1, audioManager.songLength)) },
            set: { proposedTime = $0 }
        )
        let range = 0...max(0.1, audioManager.songLength)
        VStack(spacing: -9) {
            Scrubber(value: position, range: range, onEditingChanged: editingChanged)
            .disabled(audioManager.songLength <= 0)
            .accessibilityLabel("Playback position")
            .accessibilityIdentifier("playbackPosition")
            HStack {
                Text(Duration.seconds(isSeeking ? proposedTime : audioManager.currentTime).formatted(.time(pattern: .minuteSecond)))
                Spacer()
                Text(Duration.seconds(audioManager.songLength).formatted(.time(pattern: .minuteSecond)))
            }
            .font(.caption.bold().monospacedDigit())
            .allowsHitTesting(false)
        }
        .onChange(of: audioManager.currentSong?.songName) { _, _ in isSeeking = false }
    }

    private func editingChanged(_ editing: Bool) {
        if editing { proposedTime = audioManager.currentTime }
        else { audioManager.seek(to: proposedTime) }
        isSeeking = editing
    }
}

private struct Scrubber: View {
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
            let usable = max(1, proxy.size.width)
            ZStack(alignment: .leading) {
                Rectangle().fill(.black.opacity(0.2)).frame(height: isDragging ? 10 : 6)
                Rectangle().fill(.black)
                    .frame(width: usable * fraction, height: isDragging ? 10 : 6)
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
                        value = position(at: drag.location.x, usable: usable)
                    }
                    .onEnded { drag in
                        guard isDragging else { return }
                        value = position(at: drag.location.x, usable: usable)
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
