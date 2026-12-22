import Testing
@testable import LittleRoute

struct ZoneDensityTests {
    private func scale(neighborsAt distances: [Double], margin: Double = 1_000) -> Double {
        let points = ([0] + distances).map { ContextZoneGeometry.Point(x: $0, y: 0) }
        return ZoneDensity.scale(at: 0, among: points, searchedMargin: margin)
    }

    @Test func scaleFollowsTheFourthNeighbor() {
        #expect(scale(neighborsAt: []) == 3)
        #expect(scale(neighborsAt: [10, 20, 30]) == 3)
        #expect(scale(neighborsAt: [10, 20, 30, 500]) == 3)
        #expect(scale(neighborsAt: [10, 20, 30, 400]) == 2)
        #expect(scale(neighborsAt: [10, 20, 30, 250]) == 1.5)
        #expect(scale(neighborsAt: [10, 20, 30, 200]) == 1)
    }

    @Test func unsearchedGroundIsNotTreatedAsEmpty() {
        #expect(scale(neighborsAt: [], margin: 400) == 2)
        #expect(scale(neighborsAt: [], margin: 250) == 1.5)
        #expect(scale(neighborsAt: [], margin: 40) == 1)
        #expect(scale(neighborsAt: [], margin: -20) == 1)
    }

    @Test func reachStaysWithinTheSearchHalo() {
        #expect(ZoneDensity.reach(of: 70, scale: 3) == 210)
        #expect(ZoneDensity.reach(of: 400, scale: 3) == ContextClassifier.searchRadius)
        #expect(ZoneDensity.reach(of: 600, scale: 3) == 600)
    }
}
