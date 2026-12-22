import Foundation

/// A place the user added. ContextDetector saves these as JSON in UserDefaults.
struct CustomPlace: Codable, Identifiable, Equatable, Sendable {
    /// Indoor GPS is often 30-65 m off, so smaller zones rarely work.
    static let radiusRange = 50.0...500.0
    static let defaultRadius = 150.0
    static let maximumNameLength = 60

    var id = UUID()
    let name: String
    let latitude: Double
    let longitude: Double
    /// A MusicContext storage key.
    let contextKey: String
    let radius: Double

    /// nil if the input is not a valid place.
    init?(name: String, latitude: Double, longitude: Double, contextKey: String,
          radius: Double = CustomPlace.defaultRadius) {
        self.name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maximumNameLength))
        self.latitude = latitude
        self.longitude = longitude
        self.contextKey = contextKey
        self.radius = radius.isFinite
            ? min(max(radius, Self.radiusRange.lowerBound), Self.radiusRange.upperBound) : Self.defaultRadius
        guard isValid else { return nil }
    }

    /// Decoding skips the initializer, so check this before using a decoded place.
    var isValid: Bool {
        !name.isEmpty && !contextKey.isEmpty && latitude.isFinite && longitude.isFinite &&
            abs(latitude) < 85 && abs(longitude) <= 180 && Self.radiusRange.contains(radius)
    }
}
