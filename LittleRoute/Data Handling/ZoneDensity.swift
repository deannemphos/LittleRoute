import CoreLocation

/// Widens a place's reach when few other places surround it, as in rural areas.
enum ZoneDensity {
    /// A place is crowded at a distance once this many others lie within it.
    static let neighborCount = 4

    /// Widest first. Fixed steps keep zones steady when search results vary slightly.
    static let steps: [(clearance: Double, scale: Double)] = [(450, 3), (300, 2), (225, 1.5)]

    /// Capped at the widest profile, which sets the search radius.
    static func reach(of base: CLLocationDistance, scale: Double) -> CLLocationDistance {
        max(base, min(base * scale, ContextClassifier.searchRadius))
    }

    /// `searchedMargin` is how far around the place was searched. Beyond it, other places may exist.
    static func scale(at index: Int, among points: [ContextZoneGeometry.Point], searchedMargin: Double) -> Double {
        let place = points[index]
        var counts = Array(repeating: 0, count: steps.count)
        for (other, point) in points.enumerated() where other != index {
            let distance = hypot(point.x - place.x, point.y - place.y)
            for step in steps.indices where distance <= steps[step].clearance { counts[step] += 1 }
            if counts[steps.count - 1] >= neighborCount { return 1 }
        }
        return steps.indices.first { counts[$0] < neighborCount && searchedMargin >= steps[$0].clearance }
            .map { steps[$0].scale } ?? 1
    }
}
