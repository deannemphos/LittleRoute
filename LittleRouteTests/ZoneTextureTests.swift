import CoreGraphics
import Testing
@testable import LittleRoute

struct ZoneTextureTests {
    @Test func zonesUseEveryCombinationAndMapPlacesNeverShare() {
        let found = Set(ContextClassifier.categoryMap.values).union([.traveling])
        #expect(Set(found.map(\.texture)).count == found.count)
        let zones = found.union(ContextDetector.customPlaceContexts)
        #expect(Set(zones.map(\.texture)).count
            == ZoneTexture.Grain.allCases.count * ZoneTexture.Density.allCases.count)
    }

    @Test func restaurantsAreAsDenseAsCitiesButSlightlyCoarser() {
        #expect(MusicContext.city.texture.density == MusicContext.restaurant.texture.density)
        #expect(MusicContext.city.texture.grain.rawValue < MusicContext.restaurant.texture.grain.rawValue)
    }

    @Test func dotsAreEvenlySpacedAcrossTheTileAndItsSeams() {
        for density in ZoneTexture.Density.allCases {
            let texture = ZoneTexture(grain: .fine, density: density)
            let nearest = texture.dots.map { dot in
                texture.dots.filter { $0 != dot }.map { other in
                    let x = abs(other.x - dot.x), y = abs(other.y - dot.y)
                    return hypot(min(x, texture.tile - x), min(y, texture.tile - y))
                }.min() ?? 0
            }
            #expect(nearest.allSatisfy { abs($0 - texture.spacing) < 0.001 })
        }
    }
}
