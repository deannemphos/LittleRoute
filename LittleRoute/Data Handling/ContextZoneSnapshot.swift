import Foundation
import MapKit

struct ZoneProjection: Equatable, Sendable {
    let latitude: Double
    let longitude: Double
    private static let metersPerDegree = 6_371_000.0 * Double.pi / 180

    func point(latitude: Double, longitude: Double) -> ContextZoneGeometry.Point {
        var delta = (longitude - self.longitude).truncatingRemainder(dividingBy: 360)
        if delta > 180 { delta -= 360 }
        if delta < -180 { delta += 360 }
        return .init(x: delta * Self.metersPerDegree * cos(self.latitude * .pi / 180),
                     y: (latitude - self.latitude) * Self.metersPerDegree)
    }

    func coordinate(_ point: ContextZoneGeometry.Point) -> CLLocationCoordinate2D {
        var lon = longitude + point.x / (Self.metersPerDegree * cos(latitude * .pi / 180))
        lon = (lon + 180).truncatingRemainder(dividingBy: 360)
        if lon < 0 { lon += 360 }
        return CLLocationCoordinate2D(latitude: latitude + point.y / Self.metersPerDegree,
                                     longitude: lon - 180)
    }
}

@MainActor
struct ContextZoneSnapshot {
    struct MapRegion: Identifiable {
        let id: String
        let context: MusicContext
        let polygon: MKPolygon
    }

    let geometry: ContextZoneGeometry
    let projection: ZoneProjection
    var generatedAt: Date
    let knownOnly: Bool
    let regions: [MapRegion]
    let iconSpots: [String: [ContextZoneGeometry.Point]]

    // knownOnly leaves unclaimed ground undrawn: without a search it is unknown, not Traveling.
    init(geometry: ContextZoneGeometry, projection: ZoneProjection, generatedAt: Date, knownOnly: Bool = false,
         iconSpots: [String: [ContextZoneGeometry.Point]] = [:]) {
        self.geometry = geometry
        self.projection = projection
        self.generatedAt = generatedAt
        self.knownOnly = knownOnly
        self.iconSpots = iconSpots
        self.regions = geometry.regions.compactMap { region in
            guard let context = MusicContext(storageKey: region.context),
                  !(knownOnly && region.context == ContextZoneGeometry.fallback) else { return nil }
            let holes = region.holes.map { ring in
                let coordinates = ring.map(projection.coordinate)
                return MKPolygon(coordinates: coordinates, count: coordinates.count)
            }
            let coordinates = region.outline.map(projection.coordinate)
            return MapRegion(id: region.id, context: context,
                             polygon: MKPolygon(coordinates: coordinates, count: coordinates.count,
                                                interiorPolygons: holes))
        }
    }

    func point(for location: CLLocation) -> ContextZoneGeometry.Point {
        projection.point(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
    }

    func covers(_ location: CLLocation, margin: Double = 0) -> Bool {
        let point = point(for: location)
        let bounds = geometry.bounds
        return min(point.x - bounds.minX, bounds.maxX - point.x,
                   point.y - bounds.minY, bounds.maxY - point.y) >= margin
    }
}
