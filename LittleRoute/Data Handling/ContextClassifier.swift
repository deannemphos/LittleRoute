import Foundation
import CoreLocation
import MapKit

struct ContextClassifier {
    struct Profile {
        let effectiveRadius: CLLocationDistance
        let specificity: Double // higher for less common places, which weigh more
    }

    struct Zone: Identifiable {
        let id: String
        let name: String
        let coordinate: CLLocationCoordinate2D
        let context: MusicContext
        let radius: CLLocationDistance
        let score: Double
        var isCustom = false
    }

    // Places the user pinned outrank anything found through MapKit.
    static let customSpecificity: Double = 2.0

    enum Condition: Equatable, Sendable {
        case clear, rainy, snowy
    }

    // 35 mph in m/s. Above this the user is in a vehicle, until they slow below 30 mph.
    static let drivingSpeedThreshold: CLLocationSpeed = 35 * 0.44704
    static let drivingExitSpeed: CLLocationSpeed = 30 * 0.44704

    // Debt takes at most half of a score, so it cannot remove a context entirely.
    static let maxDebt: Double = 0.5

    static func debtMultiplier(for debt: Double) -> Double {
        1.0 - min(max(debt, 0), maxDebt)
    }

    // MARK: - Weather tuning

    // A flat score, since weather has no location. It beats distant places but not ones the user is in.
    static let weatherScore: Double = 0.5

    // Applied to outdoor contexts in rain or snow.
    static let outdoorWeatherMultiplier: Double = 0.6

    // .city is excluded because most of its places are indoors.
    static let outdoorContexts: Set<MusicContext> = [.beach, .park, .water, .mountain]

    // The weather's own context, or nil in fair weather.
    static func weatherContext(for condition: Condition?) -> MusicContext? {
        switch condition {
        case .rainy: return .rainy
        case .snowy: return .snowy
        case .clear, nil: return nil
        }
    }

    // How much the weather scales a context's score.
    static func weatherMultiplier(for context: MusicContext, in condition: Condition?) -> Double {
        guard weatherContext(for: condition) != nil else { return 1.0 }
        return outdoorContexts.contains(context) ? outdoorWeatherMultiplier : 1.0
    }

    // Scales outdoor scores and adds the weather as a candidate.
    static func applyWeather(to scores: [MusicContext: Double],
                                     condition: Condition?) -> [MusicContext: Double] {
        guard let weather = weatherContext(for: condition) else { return scores }

        var adjusted: [MusicContext: Double] = [:]
        for (context, score) in scores {
            adjusted[context] = score * weatherMultiplier(for: context, in: condition)
        }
        adjusted[weather] = weatherScore
        return adjusted
    }

    // MARK: - Time of day

    enum DayPeriod: Equatable, Sendable {
        case lateNight, earlyMorning

        init?(hour: Int) {
            switch hour {
            case 22..., ..<4: self = .lateNight
            case 5..<10: self = .earlyMorning
            default: return nil
            }
        }
    }

    // Small enough to settle only close calls.
    static let favoredHourMultiplier: Double = 1.1
    static let quietHourMultiplier: Double = 0.9

    static func timeMultiplier(for context: MusicContext, in period: DayPeriod?) -> Double {
        switch (period, context) {
        case (.lateNight, .nightlife), (.earlyMorning, .restaurant), (.earlyMorning, .park):
            return favoredHourMultiplier
        case (.lateNight, .store), (.lateNight, .park), (.earlyMorning, .nightlife):
            return quietHourMultiplier
        default:
            return 1.0
        }
    }

    static func applyTime(to scores: [MusicContext: Double], period: DayPeriod?) -> [MusicContext: Double] {
        Dictionary(uniqueKeysWithValues: scores.map { ($0.key, $0.value * timeMultiplier(for: $0.key, in: period)) })
    }

    // MARK: - Profiles

    // Larger, less common places reach further than common, compact ones.
    static let profiles: [MusicContext: Profile] = [
        .beach: Profile(effectiveRadius: 600, specificity: 1.30),
        .gym: Profile(effectiveRadius: 120, specificity: 1.05),
        .restaurant: Profile(effectiveRadius: 70, specificity: 0.70),
        .store: Profile(effectiveRadius: 90, specificity: 0.80),
        .park: Profile(effectiveRadius: 600, specificity: 1.20),
        .city: Profile(effectiveRadius: 400, specificity: 0.90),
        // Outranks the places it usually sits among.
        .nightlife: Profile(effectiveRadius: 170, specificity: 1.50),
        // Above parks, since trails and marinas often sit inside one.
        .water: Profile(effectiveRadius: 400, specificity: 1.25),
        .mountain: Profile(effectiveRadius: 600, specificity: 1.25),
    ]

    // The widest profile's radius. Places beyond it would score zero.
    static var searchRadius: CLLocationDistance {
        profiles.values.map(\.effectiveRadius).max() ?? 100
    }

    // @TODO: let users customize which places belong to each context
    static let categoryMap: [MKPointOfInterestCategory: MusicContext] = {
        var map: [MKPointOfInterestCategory: MusicContext] = [:]

        for category in [MKPointOfInterestCategory.beach, .surfing, .swimming] {
            map[category] = .beach
        }
        for category in [MKPointOfInterestCategory.marina, .kayaking, .fishing] {
            map[category] = .water
        }
        for category in [MKPointOfInterestCategory.hiking, .rockClimbing, .skiing] {
            map[category] = .mountain
        }
        for category in [MKPointOfInterestCategory.fitnessCenter, .baseball, .basketball, .tennis, .soccer, .volleyball, .stadium, .golf, .bowling] {
            map[category] = .gym
        }
        for category in [MKPointOfInterestCategory.restaurant, .cafe, .bakery, .brewery, .winery, .distillery] {
            map[category] = .restaurant
        }
        for category in [MKPointOfInterestCategory.store, .foodMarket] {
            map[category] = .store
        }
        for category in [MKPointOfInterestCategory.park, .nationalPark, .campground, .rvPark, .amusementPark, .fairground, .nationalMonument] {
            map[category] = .park
        }
        for category in [MKPointOfInterestCategory.airport, .conventionCenter, .publicTransport, .hotel, .movieTheater, .musicVenue, .theater, .museum, .library, .university, .school, .planetarium, .zoo, .aquarium, .landmark] {
            map[category] = .city
        }
        map[.nightlife] = .nightlife

        return map
    }()

    static func context(for category: MKPointOfInterestCategory?) -> MusicContext? {
        guard let category else { return nil }
        return categoryMap[category]
    }

    static func profile(for context: MusicContext) -> Profile? {
        profiles[context]
    }

    static func zones(for places: [MKMapItem], around userLocation: CLLocation) -> [Zone] {
        places.compactMap { item in
            guard let context = context(for: item.pointOfInterestCategory),
                  let profile = profile(for: context),
                  let placeLocation = item.placemark.location else { return nil }
            let proximity = max(0, 1 - userLocation.distance(from: placeLocation) / profile.effectiveRadius)
            return Zone(id: zoneID(for: item, context: context), name: item.name ?? context.displayName,
                        coordinate: item.placemark.coordinate, context: context,
                        radius: profile.effectiveRadius, score: proximity * profile.specificity)
        }
    }

    // Ties break on the storage key so the result is stable.
    static func winner(of scores: [MusicContext: Double]) -> MusicContext? {
        scores.filter { $0.value > 0 }.max { lhs, rhs in
            if lhs.value == rhs.value {
                return lhs.key.storageKey > rhs.key.storageKey
            }
            return lhs.value < rhs.value
        }?.key
    }

    // MARK: - Zone identity

    static let coordinateIDPrefix = "geo-"

    // Stable across searches, so the map does not redraw unchanged zones.
    private static func zoneID(for item: MKMapItem, context: MusicContext) -> String {
        if let identifier = item.identifier {
            return "poi-\(identifier.rawValue)"
        }
        return coordinateZoneID(for: item, context: context)
    }

    // For items without a MapKit identifier. Rounding to about 11 m absorbs small coordinate drift.
    private static func coordinateZoneID(for item: MKMapItem, context: MusicContext) -> String {
        let coordinate = item.placemark.coordinate
        let latitude = String(format: "%.4f", coordinate.latitude)
        let longitude = String(format: "%.4f", coordinate.longitude)
        return "\(coordinateIDPrefix)\(context.storageKey)-\(latitude)-\(longitude)-\(item.name ?? "")"
    }
}
