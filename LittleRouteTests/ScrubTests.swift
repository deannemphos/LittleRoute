import Testing
@testable import LittleRoute

struct ScrubTests {
    @Test func theTrackFollowsTheFingerUntilItLeaves() {
        #expect(Scrub.speed(at: 0) == 1)
        #expect(Scrub.speed(at: 44) == 1)
        #expect(Scrub.time(60, draggedBy: -40, distance: 10, duration: 200) == 70)
        #expect(Scrub.time(60, draggedBy: 40, distance: 10, duration: 200) == 50)
    }

    @Test func distanceSpeedsUpTheDragEitherWay() {
        #expect(Scrub.speed(at: 88) == 2)
        #expect(Scrub.speed(at: -88) == 2)
        #expect(Scrub.speed(at: 176) == 4)
        #expect(Scrub.time(60, draggedBy: -40, distance: -176, duration: 200) == 100)
    }

    @Test func movingAwayAloneNeverMovesTheSong() {
        for distance in stride(from: -400.0, through: 400, by: 50) {
            #expect(Scrub.time(60, draggedBy: 0, distance: distance, duration: 200) == 60)
        }
        for distance in stride(from: 0.0, to: 400, by: 1) {
            #expect(abs(Scrub.speed(at: distance + 1) - Scrub.speed(at: distance)) < 0.03)
        }
    }

    @Test func draggingStopsAtBothEnds() {
        #expect(Scrub.time(5, draggedBy: 400, distance: 0, duration: 200) == 0)
        #expect(Scrub.time(195, draggedBy: -400, distance: 0, duration: 200) == 200)
    }

    @Test func progressStaysWithinTheSong() {
        #expect(Scrub.progress(50, of: 200) == 0.25)
        #expect(Scrub.progress(300, of: 200) == 1)
        #expect(Scrub.progress(3, of: 0) == 0)
    }
}
