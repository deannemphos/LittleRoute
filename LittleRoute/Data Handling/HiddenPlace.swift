import CoreLocation

/// A MapKit place the user left out of the zones. ContextDetector saves these as JSON in UserDefaults.
struct HiddenPlace: Codable, Identifiable, Equatable, Sendable {
    static let driftTolerance: CLLocationDistance = 25

    let id: String
    let name: String
    /// A MusicContext storage key.
    let contextKey: String
    let latitude: Double
    let longitude: Double

    init(_ zone: ContextClassifier.Zone) {
        id = zone.id
        name = zone.name
        contextKey = zone.context.storageKey
        latitude = zone.coordinate.latitude
        longitude = zone.coordinate.longitude
    }

    /// Coordinate ids change when MapKit moves a place slightly, so those also match by name nearby.
    func matches(_ zone: ContextClassifier.Zone) -> Bool {
        guard !zone.isCustom else { return false }
        if zone.id == id { return true }
        guard [id, zone.id].contains(where: { $0.hasPrefix(ContextClassifier.coordinateIDPrefix) }),
              zone.name == name, zone.context.storageKey == contextKey else { return false }
        return CLLocation(latitude: latitude, longitude: longitude)
            .distance(from: CLLocation(latitude: zone.coordinate.latitude, longitude: zone.coordinate.longitude))
            <= Self.driftTolerance
    }
}
