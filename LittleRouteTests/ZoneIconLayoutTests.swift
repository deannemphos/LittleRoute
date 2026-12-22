import CoreGraphics
import Testing
@testable import LittleRoute

struct ZoneIconLayoutTests {
    private typealias Geometry = ContextZoneGeometry
    private let bounds = Geometry.Bounds(minX: -370, minY: -370, maxX: 370, maxY: 370)

    private func site(_ id: String, _ context: String, x: Double, y: Double = 0, radius: Double,
                      specificity: Double = 1) -> Geometry.Site {
        .init(id: id, point: .init(x: x, y: y), context: context, radius: radius, specificity: specificity)
    }

    private func town() throws -> Geometry {
        try Geometry.build(sites: [
            site("park", "park", x: 0, radius: 600, specificity: 1.2),
            site("beach", "beach", x: -350, radius: 600, specificity: 1.3),
            site("shop", "store", x: 200, y: 180, radius: 200, specificity: 3),
            site("gym", "gym", x: 180, radius: 40, specificity: 2)
        ], bounds: bounds)
    }

    private func distance(_ a: Geometry.Point, _ b: Geometry.Point) -> Double { hypot(a.x - b.x, a.y - b.y) }

    @Test func badgeStaysInsideTheSpaceKeptClearForIcons() {
        #expect(ZoneIconLayout.badge / 2 <= ZoneIconLayout.reach)
        #expect(ZoneIconLayout.badge > ZoneIconLayout.size)
    }

    @Test func iconsClearZoneEdgesTheCharacterAndTheRim() throws {
        let geometry = try town()
        let scale = ZoneIconLayout.metersPerPoint(bounds)
        let reach = ZoneIconLayout.reach
        var placed = 0
        for seed in UInt64(0)..<20 {
            let spots = try ZoneIconLayout.spots(in: geometry, seed: seed)
            for centre in [Geometry.Point(x: 0, y: 0), .init(x: 120, y: -90), .init(x: -160, y: 140)] {
                for region in geometry.regions {
                    guard let spot = ZoneIconLayout.choose(from: spots[region.id] ?? [], centre: centre,
                                                           metersPerPoint: scale) else { continue }
                    placed += 1
                    #expect(geometry.context(at: spot) == region.context)
                    for step in 0..<72 {
                        let angle = Double(step) * .pi / 36
                        let edge = Geometry.Point(x: spot.x + cos(angle) * reach * scale,
                                                  y: spot.y + sin(angle) * reach * scale)
                        #expect(region.contains(edge, clearance: 0))
                        let x = abs(edge.x - centre.x) / scale, y = abs(edge.y - centre.y) / scale
                        #expect(max(x, y) > Size.mapCharacter / 2)
                        #expect(hypot(x, y) < Size.map / 2)
                    }
                }
            }
        }
        #expect(placed > 100)
    }

    @Test func zonesWithoutRoomHaveNoIcon() throws {
        let geometry = try town()
        let spots = try ZoneIconLayout.spots(in: geometry, seed: 1)
        let gyms = geometry.regions.filter { $0.context == "gym" }
        #expect(!gyms.isEmpty)
        #expect(gyms.allSatisfy { spots[$0.id] == nil })
        #expect(geometry.regions.filter { $0.context == "park" }.contains { spots[$0.id] != nil })
    }

    @Test func positionsVaryBetweenPlacesButNotBetweenBuilds() throws {
        let geometry = try town()
        let park = try #require(geometry.regions.first { $0.context == "park" }).id
        let centre = Geometry.Point(x: 0, y: 0)
        let scale = ZoneIconLayout.metersPerPoint(bounds)
        func choice(_ seed: UInt64) throws -> Geometry.Point? {
            ZoneIconLayout.choose(from: try ZoneIconLayout.spots(in: geometry, seed: seed)[park] ?? [],
                                  centre: centre, metersPerPoint: scale)
        }
        #expect(try choice(3) == choice(3))
        #expect(try Set((0..<10).map { try #require(try choice($0)) }).count > 5)
    }

    @Test func anIconStaysPutUntilTheCharacterReachesIt() throws {
        let geometry = try town()
        let park = try #require(geometry.regions.first { $0.context == "park" }).id
        let spots = try #require(try ZoneIconLayout.spots(in: geometry, seed: 7)[park])
        let scale = ZoneIconLayout.metersPerPoint(bounds)
        let first = try #require(ZoneIconLayout.choose(from: spots, centre: .init(x: 0, y: 0), metersPerPoint: scale))
        let moved = ZoneIconLayout.choose(from: spots, centre: first, metersPerPoint: scale)
        #expect(moved != first)
        if let moved { #expect(distance(moved, first) / scale > Size.mapCharacter / 2 + ZoneIconLayout.reach) }
    }
}
