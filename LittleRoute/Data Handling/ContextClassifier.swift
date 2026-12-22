import Foundation
import CoreLocation
import MapKit

struct ContextClassifier {
    struct Profile {
        let effectiveRadius: CLLocationDistance

        let specificity: Double // higher for less common places, which weigh more
        let debt: Double // baseline, added to the runtime debt in ContextDetector.debts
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

    // Conditions beyond nearby places. Heart rate and running are not wired up yet.
    struct Factors {
        enum Condition: Equatable, Sendable {
            case clear
            case rainy
            case snowy
        }

        var weather: Condition? = nil // from WeatherKit
        var speed: CLLocationSpeed? = nil   // m/s, from CoreLocation
        var heartRate: Int? = nil // @TODO: read from HealthKit (needs permission)
        var isRunning: Bool? = nil // @TODO: read from HealthKit
    }

    // 35 mph in m/s. Above this the user is in a vehicle.
    static let travelingSpeedThreshold: CLLocationSpeed = 35 * 0.44704

    // Speed is the only override. Weather only adjusts scores.
    static func contextOverride(for factors: Factors) -> MusicContext? {
        if let speed = factors.speed, speed > travelingSpeedThreshold {
            return .traveling
        }
        return nil
    }

    struct Evaluation {
        let context: MusicContext?
        // The winner without debt. If it differs from `context`, debt caused the switch.
        let contextIgnoringDebt: MusicContext?
        var factors: [Factors]? = nil
        let scores: [MusicContext: Double]
        let zones: [Zone]
    }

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
    static let outdoorContexts: Set<MusicContext> = [.beach, .park]

    // The weather's own context, or nil in fair weather.
    static func weatherContext(for condition: Factors.Condition?) -> MusicContext? {
        switch condition {
        case .rainy: return .rainy
        case .snowy: return .snowy
        case .clear, nil: return nil
        }
    }

    // How much the weather scales a context's score.
    static func weatherMultiplier(for context: MusicContext, in condition: Factors.Condition?) -> Double {
        guard weatherContext(for: condition) != nil else { return 1.0 }
        return outdoorContexts.contains(context) ? outdoorWeatherMultiplier : 1.0
    }

    // Scales outdoor scores and adds the weather as a candidate.
    static func applyWeather(to scores: [MusicContext: Double],
                                     condition: Factors.Condition?) -> [MusicContext: Double] {
        guard let weather = weatherContext(for: condition) else { return scores }

        var adjusted: [MusicContext: Double] = [:]
        for (context, score) in scores {
            adjusted[context] = score * weatherMultiplier(for: context, in: condition)
        }
        adjusted[weather] = weatherScore
        return adjusted
    }

    // MARK: - Profiles

    // Larger, less common places reach further than common, compact ones.
    static let profiles: [MusicContext: Profile] = [
        .beach: Profile(effectiveRadius: 600, specificity: 1.30, debt: 0.0),
        .gym: Profile(effectiveRadius: 120, specificity: 1.05, debt: 0.0),
        .restaurant: Profile(effectiveRadius: 70, specificity: 0.70, debt: 0.0),
        .store: Profile(effectiveRadius: 90, specificity: 0.80, debt: 0.0),
        .park: Profile(effectiveRadius: 600, specificity: 1.20, debt: 0.0),
        .city: Profile(effectiveRadius: 400, specificity: 0.90, debt: 0.0),
        // Outranks the places it usually sits among.
        .nightlife: Profile(effectiveRadius: 170, specificity: 1.50, debt: 0.0),
    ]

    // The widest profile's radius. Places beyond it would score zero.
    static var searchRadius: CLLocationDistance {
        profiles.values.map(\.effectiveRadius).max() ?? 100
    }

    // @TODO: let users customize which places belong to each context
    static let categoryMap: [MKPointOfInterestCategory: MusicContext] = {
        var map: [MKPointOfInterestCategory: MusicContext] = [:]

        for category in [MKPointOfInterestCategory.beach, .marina, .surfing, .swimming, .kayaking, .fishing] {
            map[category] = .beach
        }
        for category in [MKPointOfInterestCategory.fitnessCenter, .baseball, .basketball, .tennis, .soccer, .volleyball, .stadium, .skiing, .golf, .bowling] {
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

    static func classify(places: [MKMapItem], userLocation: CLLocation?) -> MusicContext? {
        evaluate(places: places, userLocation: userLocation).context
    }

    // Score = proximity × specificity × weather × debt. Speed above the threshold overrides the winner.
    static func evaluate(places: [MKMapItem],
                         userLocation: CLLocation?,
                         debts: [MusicContext: Double] = [:],
                         factors: Factors? = nil) -> Evaluation {
        let override = factors.flatMap { contextOverride(for: $0) }

        // Weather is ignored in a vehicle.
        let condition: Factors.Condition? = override == nil ? factors?.weather : nil

        guard let userLocation else {
            // Without a location, only weather can score.
            let scores = applyWeather(to: [:], condition: condition)
            let observed = override ?? winner(of: scores)
            return Evaluation(context: observed, contextIgnoringDebt: observed,
                              factors: factors.map { [$0] }, scores: scores, zones: [])
        }

        var contributions: [MusicContext: [Double]] = [:]
        var zones: [Zone] = []

        for item in places {
            guard let context = context(for: item.pointOfInterestCategory),
                  let profile = profile(for: context),
                  let placeLocation = item.placemark.location else {
                continue
            }

            let distance = userLocation.distance(from: placeLocation)
            let proximity = max(0, 1 - (distance / profile.effectiveRadius))
            let score = proximity * profile.specificity
            zones.append(
                Zone(
                    id: zoneID(for: item, context: context),
                    name: item.name ?? context.displayName,
                    coordinate: item.placemark.coordinate,
                    context: context,
                    radius: profile.effectiveRadius,
                    score: score
                )
            )
            if score > 0 {
                contributions[context, default: []].append(score)
            }
        }

        // The strongest place sets most of the score, so dense clusters do not win on count alone.
        let poiScores = contributions.mapValues { ContextZoneGeometry.score(contributions: $0) }

        // Weather applies before debt, so both winners below include it.
        let rawScores = applyWeather(to: poiScores, condition: condition)

        // Debt lowers the score of contexts that have been active for a while.
        let scores = Dictionary(uniqueKeysWithValues: rawScores.map { (context, score) in
            let debt = (debts[context] ?? 0) + (profile(for: context)?.debt ?? 0)
            return (context, score * debtMultiplier(for: debt))
        })

        // Zones keep their unweathered scores and are returned even when speed overrides.
        return Evaluation(
            context: override ?? winner(of: scores),
            contextIgnoringDebt: override ?? winner(of: rawScores),
            factors: factors.map { [$0] },
            scores: scores,
            zones: zones
        )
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
        return "geo-\(context.storageKey)-\(latitude)-\(longitude)-\(item.name ?? "")"
    }
}
