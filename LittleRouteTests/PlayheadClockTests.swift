import Testing
@testable import LittleRoute

struct PlayheadClockTests {
    private func playing(from position: Double = 0) -> PlayheadClock {
        var clock = PlayheadClock(duration: 100)
        clock.seek(to: position)
        clock.start(at: 1_000)
        return clock
    }

    @Test func countsFromTheLastReadingWhenTheNodeHasNoTime() {
        var clock = playing(from: 10)
        #expect(clock.position(at: 1_002) == 12)
        clock.sync(to: 30, at: 1_020)
        #expect(clock.position(at: 1_020) == 30)
        clock.stop(at: 1_023)
        #expect(clock.position(at: 2_000) == 33)
    }

    @Test func aLateNoticeCannotOvershootByMoreThanTheLimit() {
        var clock = playing(from: 10)
        clock.sync(to: 20, at: 1_010)
        clock.stop(at: 5_000)
        #expect(clock.position(at: 5_000) == 20 + PlayheadClock.maximumDrift)
    }

    @Test func theMomentAudioStoppedWinsOverALaterNotice() {
        var clock = playing()
        clock.stop(at: 1_002)
        clock.stop(at: 1_005)
        #expect(clock.position(at: 1_005) == 2)
    }

    @Test func staysWithinTheSongAndNeverRunsBackwards() {
        var clock = playing(from: 98)
        #expect(clock.position(at: 1_005) == 100)
        #expect(clock.position(at: 900) == 98)
        clock.sync(to: 97, at: 1_001)
        #expect(clock.position(at: 1_001) == 98)
        clock.sync(to: 500, at: 1_002)
        #expect(clock.position(at: 1_002) == 100)
    }

    @Test func seekingUsesTheRequestedTimeAndIgnoresOldReadings() {
        var clock = playing(from: 50)
        clock.seek(to: 5)
        clock.sync(to: 60, at: 1_003)
        clock.stop(at: 1_004)
        #expect(clock.position(at: 1_004) == 5)
        clock.seek(to: -3)
        #expect(clock.position(at: 1_004) == 0)
        clock.seek(to: .nan)
        #expect(clock.position(at: 1_004) == 0)
        clock.seek(to: 400)
        #expect(clock.position(at: 1_004) == 100)
    }
}
