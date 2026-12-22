import CoreGraphics

/// Where each zone's icon goes on the map disc. Sizes are points on a full-size disc.
///
/// Every spot has a fixed rank, so an icon stays put as the listener moves and only jumps
/// when its spot gets too close to the character or the rim.
enum ZoneIconLayout {
    static let size: CGFloat = 20
    /// The solid circle behind each icon, inside the space `reach` keeps clear.
    static let badge: CGFloat = 28
    static let edgeGap: CGFloat = 2
    static let characterGap: CGFloat = 4

    /// Half the diagonal, so not even a corner of the artwork can overlap.
    static let reach = size / 2 * CGFloat(2).squareRoot()

    static func metersPerPoint(_ bounds: ContextZoneGeometry.Bounds) -> Double {
        min(bounds.maxX - bounds.minX, bounds.maxY - bounds.minY) / Size.map
    }

    /// Spots in each region that clear its edges and holes, best first. Regions without room are left out.
    static func spots(in geometry: ContextZoneGeometry, seed: UInt64) throws -> [String: [ContextZoneGeometry.Point]] {
        let clearance = (reach + edgeGap) * metersPerPoint(geometry.bounds)
        let step = geometry.spacing
        var result: [String: [ContextZoneGeometry.Point]] = [:]
        for region in geometry.regions {
            try Task.checkCancellation()
            let xs = region.outline.map(\.x), ys = region.outline.map(\.y)
            guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { continue }
            var ranked: [(rank: UInt64, point: ContextZoneGeometry.Point)] = []
            for x in stride(from: ((minX + clearance) / step).rounded(.up) * step, through: maxX - clearance, by: step) {
                for y in stride(from: ((minY + clearance) / step).rounded(.up) * step, through: maxY - clearance, by: step) {
                    let point = ContextZoneGeometry.Point(x: x, y: y)
                    if region.contains(point, clearance: clearance) { ranked.append((rank(point, seed: seed), point)) }
                }
            }
            if !ranked.isEmpty { result[region.id] = ranked.sorted { $0.rank < $1.rank }.map(\.point) }
        }
        return result
    }

    /// The first spot that is inside the disc and clear of the character at its centre.
    static func choose(from spots: [ContextZoneGeometry.Point], centre: ContextZoneGeometry.Point,
                       metersPerPoint: Double) -> ContextZoneGeometry.Point? {
        spots.first { spot in
            let x = abs(spot.x - centre.x) / metersPerPoint
            let y = abs(spot.y - centre.y) / metersPerPoint
            let half = Size.mapCharacter / 2
            return hypot(x, y) + reach + edgeGap <= Size.map / 2
                && hypot(max(0, x - half), max(0, y - half)) >= reach + characterGap
        }
    }

    static func seed(latitude: Double, longitude: Double) -> UInt64 {
        mix(latitude.bitPattern ^ mix(longitude.bitPattern))
    }

    private static func rank(_ point: ContextZoneGeometry.Point, seed: UInt64) -> UInt64 {
        mix(mix(seed ^ point.x.bitPattern) ^ point.y.bitPattern)
    }

    /// SplitMix64: scrambled, but the same on every launch, unlike `Hasher`.
    private static func mix(_ value: UInt64) -> UInt64 {
        var z = value &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
