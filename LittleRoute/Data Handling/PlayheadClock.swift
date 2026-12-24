import Foundation

/// The playhead between readings of the audio node, which has no time once its engine stops.
struct PlayheadClock {
    /// Longest stretch counted without a reading, so silence is not mistaken for playback.
    static let maximumDrift: TimeInterval = 6

    let duration: TimeInterval
    private var anchor: TimeInterval = 0
    private var countingSince: TimeInterval?

    init(duration: TimeInterval) {
        self.duration = duration
    }

    func position(at now: TimeInterval) -> TimeInterval {
        guard let countingSince else { return anchor }
        return min(duration, anchor + min(Self.maximumDrift, max(0, now - countingSince)))
    }

    mutating func seek(to time: TimeInterval) {
        anchor = time.isFinite ? min(duration, max(0, time)) : 0
        countingSince = nil
    }

    mutating func start(at now: TimeInterval) {
        countingSince = now
    }

    mutating func sync(to reading: TimeInterval, at now: TimeInterval) {
        guard countingSince != nil else { return }
        anchor = max(anchor, min(duration, reading))
        countingSince = now
    }

    mutating func stop(at now: TimeInterval) {
        anchor = position(at: now)
        countingSince = nil
    }
}
