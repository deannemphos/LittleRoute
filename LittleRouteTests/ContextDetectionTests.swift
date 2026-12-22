import Testing
import Foundation
import MapKit
import CoreLocation
import WeatherKit
@testable import LittleRoute

struct ContextClassifierTests {

    @Test func mapsKnownCategoriesToContexts() {
        #expect(ContextClassifier.context(for: .beach) == .beach)
        #expect(ContextClassifier.context(for: .store) == .store)
        #expect(ContextClassifier.context(for: .fitnessCenter) == .gym)
        #expect(ContextClassifier.context(for: .restaurant) == .restaurant)
        #expect(ContextClassifier.context(for: .park) == .park)
        #expect(ContextClassifier.context(for: .airport) == .city)
        #expect(ContextClassifier.context(for: .nightlife) == .nightlife)
    }

    @Test func unmappedCategoryReturnsNil() {
        #expect(ContextClassifier.context(for: .police) == nil)
        #expect(ContextClassifier.context(for: nil) == nil)
    }

    @Test func classifyReturnsNilWhenNoPlaces() {
        let result = ContextClassifier.classify(places: [], userLocation: CLLocation(latitude: 0, longitude: 0))
        #expect(result == nil)
    }

    @Test func classifyPicksOnlyPlaceWithinItsEffectiveRadius() {
        let user = CLLocation(latitude: 0, longitude: 0)
        let far = mapItem(category: .beach, latitude: 0.01, longitude: 0.01)
        let near = mapItem(category: .store, metersEast: 60)

        let result = ContextClassifier.classify(places: [far, near], userLocation: user)
        #expect(result == .store)
    }

    @Test func largerContextCanOutscoreCloserCommonPlace() {
        let user = CLLocation(latitude: 0, longitude: 0)
        let park = mapItem(category: .park, metersEast: 150)
        let restaurant = mapItem(category: .restaurant, metersEast: 50)

        let evaluation = ContextClassifier.evaluate(places: [restaurant, park], userLocation: user)

        #expect(evaluation.context == .park)
        #expect(evaluation.scores[.park, default: 0] > evaluation.scores[.restaurant, default: 0])
    }

    @Test func nightlifeBeatsItsNeighborsOnlyUpClose() {
        let user = CLLocation(latitude: 0, longitude: 0)
        let restaurant = mapItem(category: .restaurant, metersEast: 10)
        let hotel = mapItem(category: .hotel, metersEast: 60)

        let atTheDoor = ContextClassifier.evaluate(
            places: [mapItem(category: .nightlife, metersEast: 10), restaurant, hotel], userLocation: user)
        #expect(atTheDoor.context == .nightlife)

        let downTheStreet = ContextClassifier.evaluate(
            places: [mapItem(category: .nightlife, metersEast: 100), restaurant, hotel], userLocation: user)
        #expect(downTheStreet.context == .city)
    }

    @Test func placesOutsideEffectiveRadiusRemainVisibleButDoNotScore() {
        let user = CLLocation(latitude: 0, longitude: 0)
        let restaurant = mapItem(category: .restaurant, metersEast: 75)

        let evaluation = ContextClassifier.evaluate(places: [restaurant], userLocation: user)

        #expect(evaluation.context == nil)
        #expect(evaluation.scores.isEmpty)
        #expect(evaluation.zones.count == 1)
        #expect(evaluation.zones.first?.score == 0)
    }

    @Test func contextProfilesUseDifferentEffectiveRadii() {
        let parkRadius = ContextClassifier.profile(for: .park)?.effectiveRadius
        let restaurantRadius = ContextClassifier.profile(for: .restaurant)?.effectiveRadius

        #expect(parkRadius != nil)
        #expect(restaurantRadius != nil)
        #expect(parkRadius! > restaurantRadius!)
    }

    @Test func searchRadiusCoversTheWidestProfileWithoutOvershooting() {
        let widest = ContextClassifier.profiles.values.map(\.effectiveRadius).max()
        #expect(widest == 600)

        // Places beyond the widest profile score zero, so the search stops there.
        #expect(ContextClassifier.searchRadius == widest)
    }

    @Test func specificityRanksUncommonContextsAboveCommonOnes() {
        let beach = ContextClassifier.profile(for: .beach)?.specificity
        let gym = ContextClassifier.profile(for: .gym)?.specificity
        let restaurant = ContextClassifier.profile(for: .restaurant)?.specificity

        #expect(beach! > gym!)
        #expect(gym! > restaurant!)
        #expect(restaurant! < 1.0)
        #expect(beach! > 1.0)
    }

    @Test func debtDiscountsAnOtherwiseWinningContext() {
        let user = CLLocation(latitude: 0, longitude: 0)
        let restaurant = mapItem(category: .restaurant, metersEast: 10)
        let store = mapItem(category: .store, metersEast: 40)

        let clean = ContextClassifier.evaluate(places: [restaurant, store], userLocation: user)
        #expect(clean.context == .restaurant)
        #expect(clean.contextIgnoringDebt == .restaurant)

        let indebted = ContextClassifier.evaluate(
            places: [restaurant, store],
            userLocation: user,
            debts: [.restaurant: ContextClassifier.maxDebt]
        )
        #expect(indebted.context == .store)
        // Without debt the restaurant still wins, so debt caused the switch.
        #expect(indebted.contextIgnoringDebt == .restaurant)
    }

    @Test func debtAloneCannotForceASwitchWithoutACompetingZone() {
        let user = CLLocation(latitude: 0, longitude: 0)
        let restaurant = mapItem(category: .restaurant, metersEast: 10)

        let evaluation = ContextClassifier.evaluate(
            places: [restaurant],
            userLocation: user,
            debts: [.restaurant: ContextClassifier.maxDebt]
        )

        // Debt alone cannot remove the only context present.
        #expect(evaluation.context == .restaurant)
        #expect(evaluation.scores[.restaurant, default: 0] > 0)
    }

    @Test func debtMultiplierIsClampedAndNeverZeroesAContext() {
        #expect(ContextClassifier.debtMultiplier(for: 0) == 1.0)
        #expect(ContextClassifier.debtMultiplier(for: ContextClassifier.maxDebt) == 1.0 - ContextClassifier.maxDebt)
        #expect(ContextClassifier.debtMultiplier(for: 99) == 1.0 - ContextClassifier.maxDebt)
        #expect(ContextClassifier.debtMultiplier(for: -5) == 1.0)
        #expect(ContextClassifier.debtMultiplier(for: 99) > 0)
    }

    // MARK: Zone identity

    // Test items have no MapKit identifier, so these use the coordinate fallback.
    @Test func zoneIDSurvivesCoordinateDriftForTheSamePlace() {
        let user = CLLocation(latitude: 0, longitude: 0)
        let firstPoll = mapItem(category: .restaurant, metersEast: 60, name: "Rosa's")
        // The same place, half a metre away.
        let secondPoll = mapItem(category: .restaurant, metersEast: 60.5, name: "Rosa's")

        let first = ContextClassifier.evaluate(places: [firstPoll], userLocation: user)
        let second = ContextClassifier.evaluate(places: [secondPoll], userLocation: user)

        #expect(first.zones.first?.id == second.zones.first?.id)
    }

    @Test func distinctPlacesTwentyMetresApartKeepDistinctZoneIDs() {
        let user = CLLocation(latitude: 0, longitude: 0)
        let rosas = mapItem(category: .restaurant, metersEast: 0, name: "Rosa's")
        let hanks = mapItem(category: .restaurant, metersEast: 20, name: "Hank's")

        let evaluation = ContextClassifier.evaluate(places: [rosas, hanks], userLocation: user)

        #expect(evaluation.zones.count == 2)
        #expect(evaluation.zones[0].id != evaluation.zones[1].id)
    }

    // Two places in one grid cell are told apart by name.
    @Test func neighborsInsideOneGridCellAreSplitByName() {
        let user = CLLocation(latitude: 0, longitude: 0)
        let bakery = mapItem(category: .bakery, metersEast: 30, name: "Unit A")
        let cafe = mapItem(category: .cafe, metersEast: 32, name: "Unit B")

        let evaluation = ContextClassifier.evaluate(places: [bakery, cafe], userLocation: user)

        #expect(evaluation.zones.count == 2)
        #expect(evaluation.zones[0].id != evaluation.zones[1].id)
    }

    // MARK: External factors: weather

    // The gym scores 0.96 here, above the weather's 0.5.
    @Test func strongIndoorPOISurvivesRain() {
        let user = CLLocation(latitude: 0, longitude: 0)
        let gym = mapItem(category: .fitnessCenter, metersEast: 10)
        let factors = ContextClassifier.Factors(weather: .rainy, speed: 1.5)

        let evaluation = ContextClassifier.evaluate(places: [gym], userLocation: user, factors: factors)

        #expect(evaluation.context == .gym)
        #expect(evaluation.contextIgnoringDebt == .gym)
        #expect(evaluation.scores[.rainy, default: 0] == ContextClassifier.weatherScore)
    }

    @Test func sittingInARestaurantSurvivesSnow() {
        let user = CLLocation(latitude: 0, longitude: 0)
        let restaurant = mapItem(category: .restaurant, metersEast: 5)
        let factors = ContextClassifier.Factors(weather: .snowy, speed: 0)

        let evaluation = ContextClassifier.evaluate(places: [restaurant], userLocation: user, factors: factors)
        #expect(evaluation.context == .restaurant)
    }

    // With no places nearby, the weather wins.
    @Test func openGroundInRainSelectsRainy() {
        let user = CLLocation(latitude: 0, longitude: 0)
        let factors = ContextClassifier.Factors(weather: .rainy, speed: 1.5)

        let evaluation = ContextClassifier.evaluate(places: [], userLocation: user, factors: factors)

        #expect(evaluation.context == .rainy)
        #expect(evaluation.contextIgnoringDebt == .rainy)
        #expect(evaluation.zones.isEmpty) // weather has no zone
    }

    @Test func openGroundInSnowSelectsSnowy() {
        let user = CLLocation(latitude: 0, longitude: 0)
        let evaluation = ContextClassifier.evaluate(
            places: [],
            userLocation: user,
            factors: ContextClassifier.Factors(weather: .snowy, speed: 1.5)
        )
        #expect(evaluation.context == .snowy)
    }

    // A restaurant 50 m away scores only 0.20.
    @Test func weaklyClaimedGroundLosesToRain() {
        let user = CLLocation(latitude: 0, longitude: 0)
        let restaurant = mapItem(category: .restaurant, metersEast: 50)
        let factors = ContextClassifier.Factors(weather: .rainy, speed: 1.5)

        let evaluation = ContextClassifier.evaluate(places: [restaurant], userLocation: user, factors: factors)

        #expect(evaluation.context == .rainy)
        // The restaurant is still scored and drawn.
        #expect(evaluation.scores[.restaurant, default: 0] > 0)
        #expect(evaluation.zones.count == 1)
    }

    // Rain lowers outdoor scores, so a beach can lose to it.
    @Test func rainDampsOpenAirContextsEnoughToChangeTheWinner() {
        let user = CLLocation(latitude: 0, longitude: 0)
        let beach = mapItem(category: .beach, metersEast: 300) // 0.65 clear, 0.39 wet

        let clear = ContextClassifier.evaluate(
            places: [beach], userLocation: user,
            factors: ContextClassifier.Factors(weather: .clear, speed: 1.5)
        )
        #expect(clear.context == .beach)

        let wet = ContextClassifier.evaluate(
            places: [beach], userLocation: user,
            factors: ContextClassifier.Factors(weather: .rainy, speed: 1.5)
        )
        #expect(wet.context == .rainy)
        #expect(wet.scores[.beach, default: 0] < clear.scores[.beach, default: 0])
    }

    // A nearby beach still wins in the rain.
    @Test func dampingDoesNotEraseAContextYouAreStandingIn() {
        let user = CLLocation(latitude: 0, longitude: 0)
        let beach = mapItem(category: .beach, metersEast: 100) // 1.08 clear, 0.65 wet

        let evaluation = ContextClassifier.evaluate(
            places: [beach], userLocation: user,
            factors: ContextClassifier.Factors(weather: .rainy, speed: 1.5)
        )
        #expect(evaluation.context == .beach)
    }

    @Test func weatherMultiplierSparesTheContextsWithARoof() {
        #expect(ContextClassifier.weatherMultiplier(for: .beach, in: .rainy) == ContextClassifier.outdoorWeatherMultiplier)
        #expect(ContextClassifier.weatherMultiplier(for: .park, in: .snowy) == ContextClassifier.outdoorWeatherMultiplier)
        #expect(ContextClassifier.weatherMultiplier(for: .gym, in: .rainy) == 1.0)
        #expect(ContextClassifier.weatherMultiplier(for: .restaurant, in: .rainy) == 1.0)
        #expect(ContextClassifier.weatherMultiplier(for: .store, in: .rainy) == 1.0)
        // .city is mostly indoors.
        #expect(ContextClassifier.weatherMultiplier(for: .city, in: .rainy) == 1.0)
        #expect(ContextClassifier.weatherMultiplier(for: .beach, in: .clear) == 1.0)
        #expect(ContextClassifier.weatherMultiplier(for: .beach, in: nil) == 1.0)
        #expect(ContextClassifier.outdoorWeatherMultiplier > 0)
    }

    // Weather has no profile, only the flat weatherScore.
    @Test func weatherContextsHaveNoProfileAndDoNotWidenTheSearch() {
        #expect(!ContextClassifier.profiles.keys.contains(.rainy))
        #expect(!ContextClassifier.profiles.keys.contains(.snowy))
        #expect(ContextClassifier.searchRadius == 600)
        #expect(ContextClassifier.weatherContext(for: .rainy) == .rainy)
        #expect(ContextClassifier.weatherContext(for: .snowy) == .snowy)
        #expect(ContextClassifier.weatherContext(for: .clear) == nil)
        #expect(ContextClassifier.weatherContext(for: nil) == nil)
    }

    // Being inside any place beats the weather.
    @Test func weatherScoreSitsBelowTheLeastSpecificProfile() {
        let restaurant = ContextClassifier.profile(for: .restaurant)!.specificity
        #expect(ContextClassifier.weatherScore < restaurant)
        #expect(ContextClassifier.weatherScore > restaurant / 2)
    }

    // Debt applies to weather like any other context.
    @Test func rainAccumulatesDebtLikeAnyOtherContext() {
        let user = CLLocation(latitude: 0, longitude: 0)
        let restaurant = mapItem(category: .restaurant, metersEast: 30) // scores 0.40
        let factors = ContextClassifier.Factors(weather: .rainy, speed: 1.5)

        let fresh = ContextClassifier.evaluate(places: [restaurant], userLocation: user, factors: factors)
        #expect(fresh.context == .rainy) // 0.50 beats 0.40

        let indebted = ContextClassifier.evaluate(
            places: [restaurant],
            userLocation: user,
            debts: [.rainy: ContextClassifier.maxDebt],
            factors: factors
        )
        #expect(indebted.context == .restaurant) // 0.25 loses to 0.40
        #expect(indebted.contextIgnoringDebt == .rainy)
    }

    // MARK: External factors: speed

    // Speed overrides weather.
    @Test func speedBeatsRainAtHighwaySpeed() {
        let user = CLLocation(latitude: 0, longitude: 0)
        let beach = mapItem(category: .beach, metersEast: 50)
        let factors = ContextClassifier.Factors(weather: .rainy, speed: 30)

        let evaluation = ContextClassifier.evaluate(places: [beach], userLocation: user, factors: factors)

        #expect(evaluation.context == .traveling)
        #expect(evaluation.contextIgnoringDebt == .traveling)
        #expect(!evaluation.zones.isEmpty)
        // Weather is not scored at this speed.
        #expect(evaluation.scores[.rainy] == nil)
    }

    @Test func speedBeatsSnowAtHighwaySpeed() {
        let factors = ContextClassifier.Factors(weather: .snowy, speed: 30)
        #expect(ContextClassifier.contextOverride(for: factors) == .traveling)
    }

    // Weather alone never overrides.
    @Test func weatherIsNoLongerAHardOverride() {
        #expect(ContextClassifier.contextOverride(for: ContextClassifier.Factors(weather: .rainy, speed: 1.5)) == nil)
        #expect(ContextClassifier.contextOverride(for: ContextClassifier.Factors(weather: .snowy, speed: nil)) == nil)
    }

    @Test func speedAbove35mphClassifiesAsTraveling() {
        let user = CLLocation(latitude: 0, longitude: 0)
        let beach = mapItem(category: .beach, metersEast: 50)
        let factors = ContextClassifier.Factors(weather: .clear, speed: 16) // ~36 mph

        let evaluation = ContextClassifier.evaluate(places: [beach], userLocation: user, factors: factors)
        #expect(evaluation.context == .traveling)
    }

    @Test func speedBelowThresholdDoesNotOverride() {
        let walking = ContextClassifier.Factors(weather: .clear, speed: 1.5)
        let driving33 = ContextClassifier.Factors(weather: .clear, speed: 15) // ~33.5 mph
        #expect(ContextClassifier.contextOverride(for: walking) == nil)
        #expect(ContextClassifier.contextOverride(for: driving33) == nil)
    }

    @Test func unknownFactorsDoNotOverride() {
        #expect(ContextClassifier.contextOverride(for: ContextClassifier.Factors()) == nil)

        let user = CLLocation(latitude: 0, longitude: 0)
        let beach = mapItem(category: .beach, metersEast: 50)
        let evaluation = ContextClassifier.evaluate(
            places: [beach],
            userLocation: user,
            factors: ContextClassifier.Factors(weather: .clear, speed: 1.5)
        )
        #expect(evaluation.context == .beach)
    }

    @Test func weatherKitConditionsBucketCorrectly() {
        #expect(WeatherKitProvider.bucket(.rain) == .rainy)
        #expect(WeatherKitProvider.bucket(.thunderstorms) == .rainy)
        #expect(WeatherKitProvider.bucket(.freezingRain) == .rainy)
        #expect(WeatherKitProvider.bucket(.snow) == .snowy)
        #expect(WeatherKitProvider.bucket(.blizzard) == .snowy)
        #expect(WeatherKitProvider.bucket(.wintryMix) == .snowy)
        #expect(WeatherKitProvider.bucket(.clear) == .clear)
        #expect(WeatherKitProvider.bucket(.cloudy) == .clear)
        #expect(WeatherKitProvider.bucket(.windy) == .clear)
    }

    @Test func classifyIgnoresUnmappablePlaces() {
        let user = CLLocation(latitude: 0, longitude: 0)
        let unmapped = mapItem(category: .police, latitude: 0.0001, longitude: 0.0001) // nearest, but has no context
        let beach = mapItem(category: .beach, metersEast: 200)

        let result = ContextClassifier.classify(places: [unmapped, beach], userLocation: user)
        #expect(result == .beach)
    }

    private func mapItem(category: MKPointOfInterestCategory, latitude: Double, longitude: Double, name: String? = nil) -> MKMapItem {
        let placemark = MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude))
        let item = MKMapItem(placemark: placemark)
        item.pointOfInterestCategory = category
        if let name { item.name = name }
        return item
    }

    private func mapItem(category: MKPointOfInterestCategory, metersEast: Double, name: String? = nil) -> MKMapItem {
        mapItem(category: category, latitude: 0, longitude: metersEast / 111_320, name: name)
    }
}

// Replaces LocationHandler, so tests need no location access or MapKit.
@MainActor
private final class StubPOIProvider: POIProviding {
    var currentLocation: CLLocation?
    // Set by the detector in start().
    var onLocationUpdate: ((CLLocation) -> Void)?
    // What the next search returns.
    var searchResult: Result<[MKMapItem], Error> = .success([])

    // Search count and radius, which the detector does not expose.
    private(set) var searchCount = 0
    private(set) var lastRequestedRadius: CLLocationDistance?

    func getPointsOfInterest(radius: CLLocationDistance,
                             filter: [MKPointOfInterestCategory]?,
                             completion: @escaping @MainActor (Result<[MKMapItem], Error>) -> Void) {
        searchCount += 1
        lastRequestedRadius = radius
        completion(searchResult)
    }
}

private struct StubSearchError: Error {}

// Replaces UserDefaults, so tests do not share saved state.
private final class StubStateStore: KeyValueStoring {
    private var values: [String: Any] = [:]

    func data(forKey defaultName: String) -> Data? { values[defaultName] as? Data }
    func double(forKey defaultName: String) -> Double { values[defaultName] as? Double ?? 0 }
    // nil removes the value, as in UserDefaults.
    func set(_ value: Any?, forKey defaultName: String) {
        if let value {
            values[defaultName] = value
        } else {
            values[defaultName] = nil
        }
    }

    func removeObject(forKey defaultName: String) { values[defaultName] = nil }
}

// The state format saved by old builds: display names and no version.
// Written out so it does not follow changes to the current format.
private struct LegacyPersistedState: Codable {
    let confirmedContext: String
    let debts: [String: Double]
    let bufferedContext: String?
    let bufferExpiry: Date?
    let savedAt: Date
}

// Shared by several detectors, so time can pass between simulated launches.
private final class StubClock {
    var current = Date(timeIntervalSince1970: 0)
    func advance(_ interval: TimeInterval) { current = current.addingTimeInterval(interval) }
}

@MainActor
final class ContextDetectorTests {

    // The detector holds this weakly, so the suite has to own it.
    private let poiProvider = StubPOIProvider()

    // Shared by every detector in a test, to simulate a relaunch.
    private let clock = StubClock()
    private let store = StubStateStore()
    private var activeDetector: ContextDetector?

    private func makeDetector(initial: MusicContext = .all) -> (ContextDetector, (TimeInterval) -> Void) {
        let detector = ContextDetector(
            poiProvider: poiProvider,
            initialContext: initial,
            minimumSearchDisplacement: 50, // the search gating tests rely on this
            dwellDuration: 30,
            debtAccumulationDuration: 480, // fixed so the debt arithmetic is predictable
            switchBufferDuration: 180,
            minimumResidenceDuration: 0,
            maximumEvidenceGap: 60,
            minimumEvidenceSamples: 2,
            varietyEnabled: true,
            store: store,
            weatherProvider: nil
        )
        let clock = self.clock
        detector.now = { clock.current }
        activeDetector = detector
        let provider = poiProvider
        let advance: (TimeInterval) -> Void = { interval in
            clock.advance(interval)
            if let previous = provider.currentLocation {
                provider.currentLocation = CLLocation(coordinate: previous.coordinate, altitude: 0,
                    horizontalAccuracy: 10, verticalAccuracy: 10, course: 0, speed: 0, timestamp: clock.current)
            }
        }
        return (detector, advance)
    }

    private func location(metersEast: Double) -> CLLocation {
        CLLocation(coordinate: .init(latitude: 0, longitude: metersEast / 111_320), altitude: 0,
                   horizontalAccuracy: 10, verticalAccuracy: 10, course: 0, speed: 0, timestamp: clock.current)
    }

    // Waits for the detector's pending main-queue work to finish.
    private func settle() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { continuation.resume() }
        }
        await activeDetector?.waitForPendingGeometry()
    }

    // MARK: Lifecycle

    @Test func startSubscribesToLocationDeliveryAndStopUnsubscribes() {
        let (detector, _) = makeDetector()
        #expect(poiProvider.onLocationUpdate == nil)

        detector.start()
        #expect(poiProvider.onLocationUpdate != nil)

        detector.stop()
        #expect(poiProvider.onLocationUpdate == nil)
    }

    @Test func stopBeforeStartIsHarmless() {
        let (detector, _) = makeDetector()
        detector.stop()
        #expect(poiProvider.onLocationUpdate == nil)

        // Starting still works afterwards.
        detector.start()
        #expect(poiProvider.onLocationUpdate != nil)
    }

    @Test func repeatedStartsKeepASingleSubscription() {
        let (detector, _) = makeDetector()
        detector.start()
        detector.start()
        // The second start added nothing, so one stop is enough.
        detector.stop()
        #expect(poiProvider.onLocationUpdate == nil)
    }

    // MARK: Search gating
    // Time is advanced past the 10 s rate limit first, so only distance is tested.
    // Each test ends with stop() to keep the detector alive until then.

    @Test @MainActor func stationaryUserTriggersNoRepeatSearches() async {
        let (detector, advance) = makeDetector()
        poiProvider.currentLocation = location(metersEast: 0)

        detector.start() // start() evaluates once
        await settle()
        #expect(poiProvider.searchCount == 1)

        for _ in 0..<4 {
            advance(15)
            poiProvider.onLocationUpdate?(poiProvider.currentLocation!)
            await settle()
        }

        #expect(poiProvider.searchCount == 1)

        // Evaluation continued without a new search, so traveling was confirmed after 30 s.
        #expect(detector.confirmedContext == .traveling)

        detector.stop()
    }

    @Test @MainActor func movingBeyondTheThresholdEarnsAFreshSearch() async {
        let (detector, advance) = makeDetector()
        poiProvider.currentLocation = location(metersEast: 0)

        detector.start()
        await settle()
        #expect(poiProvider.searchCount == 1)

        // Too short a move to search again.
        advance(15)
        poiProvider.currentLocation = location(metersEast: 30)
        poiProvider.onLocationUpdate?(poiProvider.currentLocation!)
        await settle()
        #expect(poiProvider.searchCount == 1)

        // Far enough to search again.
        advance(15)
        poiProvider.currentLocation = location(metersEast: 120)
        poiProvider.onLocationUpdate?(poiProvider.currentLocation!)
        await settle()
        #expect(poiProvider.searchCount == 2)

        detector.stop()
    }

    // A failed search must not block the next one.
    @Test @MainActor func failedSearchDoesNotArmTheDisplacementGate() async {
        let (detector, advance) = makeDetector()
        poiProvider.currentLocation = location(metersEast: 0)
        poiProvider.searchResult = .failure(StubSearchError())

        detector.start()
        await settle()
        #expect(poiProvider.searchCount == 1)

        advance(15)
        poiProvider.onLocationUpdate?(poiProvider.currentLocation!) // same spot
        await settle()
        #expect(poiProvider.searchCount == 2)

        detector.stop()
    }

    // The detector uses the classifier's radius unchanged.
    @Test @MainActor func detectorAsksForTheClassifierRadius() async {
        let (detector, _) = makeDetector()
        poiProvider.currentLocation = location(metersEast: 0)

        detector.start()
        await settle()

        #expect(poiProvider.lastRequestedRadius == ContextClassifier.searchRadius + 540)

        detector.stop()
    }

    // MARK: Dwell

    @Test func sameContextObservationDoesNotSwitch() {
        let (detector, advance) = makeDetector(initial: .beach)
        detector.process(observation: .beach)
        advance(60)
        detector.process(observation: .beach)
        #expect(detector.confirmedContext == .beach)
        #expect(detector.candidateContext == nil)
    }

    @Test func noSwitchBeforeDwellWindowElapses() {
        let (detector, advance) = makeDetector(initial: .all)
        detector.process(observation: .beach) // candidate starts
        advance(10)
        detector.process(observation: .beach) // only 10s elapsed
        #expect(detector.confirmedContext == .all)
        #expect(detector.candidateContext == .beach)
    }

    @Test func switchesAfterDwellWindow() {
        let (detector, advance) = makeDetector(initial: .all)

        detector.process(observation: .store)
        advance(30)
        detector.process(observation: .store)

        #expect(detector.confirmedContext == .store)
        #expect(detector.candidateContext == nil)
    }

    @Test func revertingObservationResetsCandidate() {
        let (detector, advance) = makeDetector(initial: .all)
        detector.process(observation: .beach)
        advance(20)
        detector.process(observation: .all) // back to the confirmed context, so the candidate is dropped
        #expect(detector.candidateContext == nil)

        advance(20)
        detector.process(observation: .beach) // the dwell time restarts
        #expect(detector.confirmedContext == .all)
        #expect(detector.candidateContext == .beach)
    }

    @Test func differentCandidateRestartsDwellClock() {
        let (detector, advance) = makeDetector(initial: .all)
        detector.process(observation: .beach)
        advance(25)
        detector.process(observation: .store) // a new candidate restarts the dwell time
        advance(10)
        detector.process(observation: .store) // only 10s on the new candidate
        #expect(detector.confirmedContext == .all)
        advance(20)
        detector.process(observation: .store) // 30s elapsed on .store
        #expect(detector.confirmedContext == .store)
    }

    @Test func nilObservationPromotesToTraveling() {
        let (detector, advance) = makeDetector(initial: .beach)

        detector.process(observation: nil)
        advance(30)
        detector.process(observation: nil)

        #expect(detector.confirmedContext == .traveling)
    }

    // MARK: Debt

    @Test func debtAccruesOnlyForConfirmedContextWhileMoving() {
        let (detector, advance) = makeDetector(initial: .restaurant)
        detector.tickDebt(isMoving: true) // starts the debt clock
        advance(96)
        detector.tickDebt(isMoving: true) // 0.5 * 96/480 = 0.1
        #expect(abs(detector.debt(for: .restaurant) - 0.1) < 0.0001)
        #expect(detector.debt(for: .store) == 0)
    }

    @Test func debtDoesNotAccrueWhileStationary() {
        let (detector, advance) = makeDetector(initial: .restaurant)
        detector.tickDebt(isMoving: false)
        advance(600)
        detector.tickDebt(isMoving: false) // 10 minutes parked
        #expect(detector.debt(for: .restaurant) == 0)
    }

    @Test func debtDecaysWhileStationary() {
        let (detector, advance) = makeDetector(initial: .restaurant)
        detector.tickDebt(isMoving: true)
        advance(192)
        detector.tickDebt(isMoving: true) // builds 0.2
        advance(96)
        detector.tickDebt(isMoving: false) // decays 0.1
        #expect(abs(detector.debt(for: .restaurant) - 0.1) < 0.0001)
    }

    @Test func debtIsCappedAtMax() {
        let (detector, advance) = makeDetector(initial: .restaurant)
        detector.tickDebt(isMoving: true)
        advance(48_000) // well past the maximum
        detector.tickDebt(isMoving: true)
        #expect(detector.debt(for: .restaurant) == ContextClassifier.maxDebt)
    }

    @Test func debtAccumulationDurationReadsUserDefault() {
        let key = ContextDetector.debtAccumulationDefaultsKey
        let original = UserDefaults.standard.object(forKey: key)
        defer {
            if let original { UserDefaults.standard.set(original, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }

        UserDefaults.standard.set(120.0, forKey: key)
        let detector = ContextDetector(poiProvider: poiProvider, weatherProvider: nil)
        #expect(detector.debtAccumulationDuration == 120)

        UserDefaults.standard.removeObject(forKey: key)
        let fallback = ContextDetector(poiProvider: poiProvider, weatherProvider: nil)
        #expect(fallback.debtAccumulationDuration == ContextDetector.defaultDebtAccumulationDuration)
    }

    // MARK: Buffer zone

    @Test func debtDrivenSwitchArmsBufferAgainstFlapping() {
        let (detector, advance) = makeDetector(initial: .restaurant)
        // Without debt the restaurant would still win.
        detector.process(observation: .store, observationIgnoringDebt: .restaurant)
        advance(30)
        detector.process(observation: .store, observationIgnoringDebt: .restaurant)
        #expect(detector.confirmedContext == .store)
        #expect(detector.bufferedContext == .restaurant)

        // The previous context is blocked while buffered.
        detector.process(observation: .restaurant, observationIgnoringDebt: .restaurant)
        #expect(detector.candidateContext == nil)
        advance(30)
        detector.process(observation: .restaurant, observationIgnoringDebt: .restaurant)
        #expect(detector.confirmedContext == .store)

        // After the 180 s buffer it can win again.
        advance(150)
        detector.process(observation: .restaurant, observationIgnoringDebt: .restaurant)
        #expect(detector.candidateContext == .restaurant)
        advance(30)
        detector.process(observation: .restaurant, observationIgnoringDebt: .restaurant)
        #expect(detector.confirmedContext == .restaurant)
    }

    @Test func naturalSwitchDoesNotArmBuffer() {
        let (detector, advance) = makeDetector(initial: .restaurant)
        detector.process(observation: .park, observationIgnoringDebt: .park)
        advance(30)
        detector.process(observation: .park, observationIgnoringDebt: .park)
        #expect(detector.confirmedContext == .park)
        #expect(detector.bufferedContext == nil)
    }

    @Test func bufferReleasesEarlyOnceDebtDrains() {
        let (detector, advance) = makeDetector(initial: .restaurant)
        // Build a small debt while moving.
        detector.tickDebt(isMoving: true)
        advance(48)
        detector.tickDebt(isMoving: true) // 0.05 debt
        // A debt-driven switch away from the restaurant.
        detector.process(observation: .store, observationIgnoringDebt: .restaurant)
        advance(30)
        detector.process(observation: .store, observationIgnoringDebt: .restaurant)
        #expect(detector.bufferedContext == .restaurant)

        // Debt drains before the 180 s buffer ends.
        advance(48)
        detector.tickDebt(isMoving: false)
        #expect(detector.debt(for: .restaurant) == 0)
        #expect(detector.bufferedContext == nil)
    }

    // MARK: Persistence
    // Two detectors sharing a store and clock simulate a relaunch.
    // Most tests set no location, so start() only restores saved state.

    @Test func firstLaunchWithNothingSavedKeepsTheInitialContext() {
        let (detector, _) = makeDetector(initial: .all)
        detector.start()

        #expect(detector.confirmedContext == .all)
        #expect(detector.debts.isEmpty)
        #expect(detector.bufferedContext == nil)

        detector.stop()
    }

    @Test func relaunchRestoresTheConfirmedContext() {
        let (first, advance) = makeDetector(initial: .all)
        first.process(observation: .store)
        advance(30)
        first.process(observation: .store)
        #expect(first.confirmedContext == .store)

        // Relaunched four minutes later.
        advance(240)
        let (second, _) = makeDetector(initial: .all)
        second.start()

        // Restored, not the .all it was created with.
        #expect(second.confirmedContext == .store)

        second.stop()
    }

    @Test func relaunchRestoresDebtDecayedByTheTimeWeWereGone() {
        let (first, advance) = makeDetector(initial: .restaurant)
        first.tickDebt(isMoving: true) // starts the debt clock
        advance(192)
        first.tickDebt(isMoving: true) // 0.5 * 192/480 = 0.2

        // 96 s away removes 0.1.
        advance(96)
        let (second, _) = makeDetector(initial: .all)
        second.start()

        #expect(abs(second.debt(for: .restaurant) - 0.1) < 0.0001)
        #expect(second.confirmedContext == .restaurant)

        second.stop()
    }

    // Debt drains while the app is closed but never grows.
    @Test func timeAwayDrainsDebtRatherThanAccruingIt() {
        let (first, advance) = makeDetector(initial: .restaurant)
        first.tickDebt(isMoving: true)
        advance(4_800)
        first.tickDebt(isMoving: true) // reaches maxDebt
        #expect(first.debt(for: .restaurant) == ContextClassifier.maxDebt)

        // Longer than the 8 minutes needed to drain.
        advance(3_600)
        let (second, _) = makeDetector(initial: .all)
        second.start()

        #expect(second.debt(for: .restaurant) == 0)
        // Recent enough for the context to be restored.
        #expect(second.confirmedContext == .restaurant)

        second.stop()
    }

    // MARK: Staleness

    @Test func stateOlderThanTheCutoffIsDiscardedRatherThanRestored() {
        let (first, advance) = makeDetector(initial: .all)
        first.process(observation: .beach)
        advance(30)
        first.process(observation: .beach)
        #expect(first.confirmedContext == .beach)

        // Too old to restore.
        advance(ContextDetector.defaultMaximumRestoreAge + 1)
        let (second, _) = makeDetector(initial: .all)
        second.start()

        #expect(second.confirmedContext == .all) // the default, not .beach
        #expect(second.debts.isEmpty)
        // Old state is deleted, not just ignored.
        #expect(store.data(forKey: ContextDetector.stateDefaultsKey) == nil)

        second.stop()
    }

    // Old builds saved display names, so their state is discarded completely.
    @Test func stateFromBeforeTheContextKeySplitIsDiscardedWholesale() throws {
        let legacy = LegacyPersistedState(
            confirmedContext: "Beaches", // the old spelling
            debts: ["Restaurants": 0.3],
            bufferedContext: nil,
            bufferExpiry: nil,
            savedAt: clock.current // recent, so age is not the reason it is rejected
        )
        store.set(try JSONEncoder().encode(legacy), forKey: ContextDetector.stateDefaultsKey)

        let (detector, _) = makeDetector(initial: .all)
        detector.start()

        #expect(detector.confirmedContext == .all) // the default, not .beach
        #expect(detector.debts.isEmpty)
        // Deleted, so it is not read again.
        #expect(store.data(forKey: ContextDetector.stateDefaultsKey) == nil)

        detector.stop()
    }

    @Test func stateExactlyAtTheCutoffStillRestores() {
        let (first, advance) = makeDetector(initial: .all)
        first.process(observation: .beach)
        advance(30)
        first.process(observation: .beach) // the last save

        advance(ContextDetector.defaultMaximumRestoreAge) // exactly at the limit
        let (second, _) = makeDetector(initial: .all)
        second.start()

        #expect(second.confirmedContext == .beach)

        second.stop()
    }

    // MARK: Not restored

    @Test func dwellCandidateDoesNotSurviveARelaunch() {
        let (first, advance) = makeDetector(initial: .all)
        first.process(observation: .beach) // the candidate starts
        advance(29) // one second before it is confirmed
        first.process(observation: .beach)
        #expect(first.candidateContext == .beach)

        // Relaunched an hour later.
        advance(3_600)
        let (second, _) = makeDetector(initial: .all)
        second.start()
        #expect(second.candidateContext == nil)
        #expect(second.candidateSince == nil)

        // The full dwell time is needed again.
        second.process(observation: .beach)
        advance(29)
        second.process(observation: .beach)
        #expect(second.confirmedContext == .all)
        advance(1)
        second.process(observation: .beach)
        #expect(second.confirmedContext == .beach)

        second.stop()
    }

    // Search results are not saved, so a new launch always searches.
    @Test @MainActor func relaunchAlwaysSearchesRatherThanReusingTheCache() async {
        poiProvider.currentLocation = location(metersEast: 0)

        let (first, advance) = makeDetector(initial: .all)
        first.start()
        await settle()
        #expect(poiProvider.searchCount == 1)
        first.stop()

        // The same spot, where a running app would not search again.
        advance(30)
        let (second, _) = makeDetector(initial: .all)
        second.start()
        await settle()
        #expect(poiProvider.searchCount == 2)

        second.stop()
    }

    // MARK: Buffer

    @Test func switchBufferSurvivesARelaunchInsideItsWindow() {
        let (first, advance) = makeDetector(initial: .restaurant)
        // The buffer ends early without debt, so both must be restored.
        first.tickDebt(isMoving: true)
        advance(192)
        first.tickDebt(isMoving: true) // 0.2 debt on the restaurant
        first.process(observation: .store, observationIgnoringDebt: .restaurant)
        advance(30)
        first.process(observation: .store, observationIgnoringDebt: .restaurant)
        #expect(first.bufferedContext == .restaurant)

        // Relaunched 30 s into the 180 s buffer.
        advance(30)
        let (second, _) = makeDetector(initial: .all)
        second.start()
        #expect(second.bufferedContext == .restaurant)
        #expect(second.debt(for: .restaurant) > 0)

        // The buffer still blocks the previous context.
        second.process(observation: .restaurant, observationIgnoringDebt: .restaurant)
        advance(30)
        second.process(observation: .restaurant, observationIgnoringDebt: .restaurant)
        #expect(second.confirmedContext == .store)

        second.stop()
    }

    @Test func expiredSwitchBufferIsNotRestored() {
        let (first, advance) = makeDetector(initial: .restaurant)
        first.tickDebt(isMoving: true)
        advance(4_800)
        first.tickDebt(isMoving: true) // maxDebt, so it outlasts the gap below
        first.process(observation: .store, observationIgnoringDebt: .restaurant)
        advance(30)
        first.process(observation: .store, observationIgnoringDebt: .restaurant)
        #expect(first.bufferedContext == .restaurant)

        // Relaunched after the buffer ended.
        advance(300)
        let (second, _) = makeDetector(initial: .all)
        second.start()

        #expect(second.bufferedContext == nil)
        #expect(second.debt(for: .restaurant) > 0) // the debt is restored
        #expect(second.confirmedContext == .store)

        second.stop()
    }
}
