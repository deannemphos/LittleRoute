import Testing
import Foundation
import CoreLocation
import MapKit
@testable import LittleRoute

@MainActor
final class DetectorFlowTests {
    private final class Provider: POIProviding {
        var currentLocation: CLLocation?
        var onLocationUpdate: ((CLLocation) -> Void)?
        var requests: [(@MainActor (Result<[MKMapItem], Error>) -> Void)] = []
        func getPointsOfInterest(radius: CLLocationDistance, filter: [MKPointOfInterestCategory]?,
                                 completion: @escaping @MainActor (Result<[MKMapItem], Error>) -> Void) {
            requests.append(completion)
        }
    }

    private final class Weather: WeatherProviding {
        var requests: [(ContextClassifier.Condition?) -> Void] = []
        func currentCondition(at location: CLLocation,
                              completion: @escaping (ContextClassifier.Condition?) -> Void) {
            requests.append(completion)
        }
    }

    private final class Store: KeyValueStoring {
        var values: [String: Any] = [:]
        var writes = 0
        func data(forKey key: String) -> Data? { values[key] as? Data }
        func double(forKey key: String) -> Double { values[key] as? Double ?? 0 }
        func set(_ value: Any?, forKey key: String) {
            writes += 1
            values[key] = value
        }
        func removeObject(forKey key: String) { values.removeValue(forKey: key) }
    }

    private let provider = Provider()
    private let store = Store()
    private var clock = Date(timeIntervalSince1970: 1_000)
    private let midday = Calendar.fixed(hoursFromGMT: 12)

    private func detector() -> ContextDetector {
        let detector = ContextDetector(poiProvider: provider, store: store, weatherProvider: nil)
        detector.now = { self.clock }
        detector.calendar = midday
        return detector
    }

    private func deliver(_ seconds: Double, accuracy: Double = 10, age: Double = 0, speed: Double = 0,
                         metersEast: Double = 0) {
        clock = Date(timeIntervalSince1970: 1_000 + seconds)
        let location = CLLocation(coordinate: .init(latitude: 0, longitude: metersEast / 111_195), altitude: 0,
                                  horizontalAccuracy: accuracy, verticalAccuracy: 10,
                                  course: 0, speed: speed, timestamp: clock.addingTimeInterval(-age))
        provider.currentLocation = location
        provider.onLocationUpdate?(location)
    }

    @Test func cachedFixesFinishDwellWithoutBuyingAnotherSearch() async {
        let detector = detector()
        deliver(0)
        detector.start()
        provider.requests[0](.success([]))
        await detector.waitForPendingGeometry()
        for time in stride(from: 5.0, through: 25.0, by: 5) { deliver(time) }
        #expect(detector.confirmedContext == .all)
        deliver(30)
        #expect(detector.confirmedContext == .traveling)
        #expect(provider.requests.count == 1)
        #expect(detector.debts.isEmpty)
        #expect(!detector.varietyEnabled)
        deliver(35)
        #expect(store.writes == 1)
        detector.stop()
    }

    @Test func varietyOutlivesExpiredContextAndDebtWritesAreBatched() {
        let detector = detector()
        detector.setVarietyEnabled(true)
        let writes = store.writes
        detector.tickDebt(isMoving: true)
        for _ in 1...20 {
            clock.addTimeInterval(1)
            detector.tickDebt(isMoving: true)
        }
        #expect(store.writes == writes)
        detector.stop()
        #expect(store.writes == writes + 1)
        clock.addTimeInterval(ContextDetector.defaultMaximumRestoreAge + 1)
        let restored = self.detector()
        restored.start()
        #expect(restored.varietyEnabled)
        #expect(restored.debts.isEmpty)
        restored.stop()
    }

    @Test func weatherIsSingleFlightAndExpiresBeforeReuse() {
        let weather = Weather()
        let detector = ContextDetector(poiProvider: provider, store: store, weatherProvider: weather)
        detector.now = { self.clock }
        detector.calendar = midday
        deliver(0)
        detector.start()
        deliver(5)
        #expect(weather.requests.count == 1)
        weather.requests[0](.rainy)
        deliver(10)
        #expect(detector.latestWeather == .rainy)
        deliver(600)
        #expect(detector.latestWeather == nil)
        deliver(601, metersEast: 2_500)
        weather.requests[1](.snowy)
        #expect(detector.latestWeather == nil)
        detector.stop()
        detector.start()
        weather.requests[2](.rainy)
        #expect(detector.latestWeather == nil)
        weather.requests[3](.clear)
        #expect(detector.latestWeather == .clear)
        detector.stop()
    }

    @Test func searchesNearCoverageEdgeRatherThanEveryBlock() async {
        let detector = detector()
        deliver(0)
        detector.start()
        provider.requests[0](.success([]))
        await detector.waitForPendingGeometry()
        deliver(15, metersEast: 150)
        #expect(provider.requests.count == 1)
        deliver(30, metersEast: 260)
        #expect(provider.requests.count == 2)
        detector.stop()
    }

    @Test func renamingPlaceReusesPolygonsAndPreservesEvidence() async throws {
        let detector = detector()
        let home = try #require(CustomPlace(name: "Home", latitude: 0, longitude: 0, contextKey: "home"))
        detector.addCustomPlace(home)
        deliver(0)
        detector.start()
        provider.requests[0](.success([]))
        await detector.waitForPendingGeometry()
        let polygon = try #require(detector.snapshot?.regions.first?.polygon)
        let since = detector.candidateSince
        deliver(10)
        var renamed = try #require(CustomPlace(name: "House", latitude: 0, longitude: 0, contextKey: "home"))
        renamed.id = home.id
        detector.updateCustomPlace(renamed)
        await detector.waitForPendingGeometry()
        #expect(detector.snapshot?.regions.first?.polygon === polygon)
        #expect(detector.zones.map(\.name) == ["House"])
        #expect(detector.candidateSince == since)
        #expect(self.detector().customPlaces == [renamed])
        detector.stop()
    }

    @Test func invalidFixesCannotSpendSearchBudgetOrAdvanceDwell() {
        let detector = detector()
        deliver(0, accuracy: -1)
        detector.start()
        deliver(5, accuracy: 100)
        deliver(10, age: 30)
        #expect(provider.requests.isEmpty)
        #expect(detector.confirmedContext == .all)
        #expect(detector.candidateContext == nil)
        detector.stop()
    }

    @Test func repeatedRefreshesCoalesceAndDoNotForcePlayback() async {
        let detector = detector()
        deliver(0)
        detector.start()
        for _ in 0..<20 { detector.refreshNow() }
        #expect(provider.requests.count == 1)
        provider.requests[0](.success([]))
        await detector.waitForPendingGeometry()
        #expect(detector.confirmedContext == .all)
        #expect(detector.canSwitchNow)
        detector.switchNow()
        #expect(detector.confirmedContext == .traveling)
        deliver(15)
        #expect(provider.requests.count == 1)
        detector.stop()
    }

    @Test func stationaryRefreshWaitsForFreshEvidenceThenSearchesOnce() async {
        let detector = detector()
        deliver(0)
        detector.start()
        provider.requests[0](.success([]))
        await detector.waitForPendingGeometry()
        detector.switchNow()
        clock.addTimeInterval(600)
        detector.refreshNow()
        #expect(detector.pendingRefresh)
        #expect(provider.requests.count == 1)
        deliver(605)
        #expect(!detector.pendingRefresh)
        #expect(provider.requests.count == 2)
        detector.stop()
    }

    @Test func movingCoverageDoesNotResetHighSpeedDwell() async {
        let detector = detector()
        deliver(0, speed: 30)
        detector.start()
        for i in 0...2 {
            if i > 0 { deliver(Double(i * 10), speed: 30, metersEast: Double(i * 300)) }
            provider.requests[i](.success([]))
            await detector.waitForPendingGeometry()
        }
        deliver(30, speed: 30, metersEast: 900)
        #expect(detector.confirmedContext == .driving)
        detector.stop()
    }

    @Test func cancelledRequestCannotPublishAfterRestart() async {
        let detector = detector()
        deliver(0)
        detector.start()
        let obsolete = provider.requests[0]
        detector.stop()
        deliver(20)
        detector.start()
        #expect(provider.requests.count == 2)
        obsolete(.success([]))
        await detector.waitForPendingGeometry()
        #expect(detector.snapshot == nil)
        #expect(detector.isSearching)
        provider.requests[1](.success([]))
        await detector.waitForPendingGeometry()
        #expect(detector.snapshot != nil)
        #expect(!detector.isSearching)
        detector.stop()
    }

    @Test func speedTransitionStillNeedsFreshDwellEvidence() {
        let detector = detector()
        deliver(0, speed: 20)
        detector.start()
        for time in stride(from: 5.0, through: 25.0, by: 5) { deliver(time, speed: 20) }
        #expect(detector.confirmedContext == .all)
        deliver(30, speed: 20)
        #expect(detector.confirmedContext == .driving)
        #expect(detector.musicReason == "High-speed travel")
        #expect(provider.requests.count == 1)
        detector.stop()
    }

    @Test func staleCandidateCannotBeManuallyPromoted() async {
        let detector = detector()
        deliver(0)
        detector.start()
        provider.requests[0](.success([]))
        await detector.waitForPendingGeometry()
        #expect(detector.canSwitchNow)
        clock.addTimeInterval(16)
        #expect(!detector.canSwitchNow)
        detector.switchNow()
        #expect(detector.confirmedContext == .all)
        detector.stop()
    }

    @Test func changedBoundarySourcesRestartEvidenceEvenWhenOwnershipMatches() async {
        func park(metersEast: Double) -> MKMapItem {
            let item = MKMapItem(placemark: MKPlacemark(coordinate:
                .init(latitude: 0, longitude: metersEast / 111_195)))
            item.name = "Fixture Park"
            item.pointOfInterestCategory = .park
            return item
        }
        let detector = detector()
        deliver(0)
        detector.start()
        provider.requests[0](.success([park(metersEast: 0)]))
        await detector.waitForPendingGeometry()
        for time in stride(from: 5.0, through: 25.0, by: 5) { deliver(time) }
        detector.refreshNow()
        #expect(provider.requests.count == 2)
        provider.requests[1](.success([park(metersEast: 100)]))
        await detector.waitForPendingGeometry()
        #expect(detector.geographicContext == .park)
        #expect(detector.candidateSince == clock)
        for time in stride(from: 30.0, through: 50.0, by: 5) { deliver(time) }
        #expect(detector.confirmedContext == .all)
        deliver(55)
        #expect(detector.confirmedContext == .park)
        detector.stop()
    }

    private func place(_ category: MKPointOfInterestCategory, metersEast: Double, metersNorth: Double = 0) -> MKMapItem {
        let item = MKMapItem(placemark: MKPlacemark(coordinate:
            .init(latitude: metersNorth / 111_195, longitude: metersEast / 111_195)))
        item.name = "Fixture \(category.rawValue) \(metersEast) \(metersNorth)"
        item.pointOfInterestCategory = category
        return item
    }

    @Test func isolatedRestaurantReachesFartherThanACrowdedOne() async {
        func context(neighbors: [MKMapItem]) async -> (MusicContext?, Double?) {
            let detector = detector()
            deliver(0)
            detector.start()
            provider.requests.last?(.success([place(.restaurant, metersEast: 150)] + neighbors))
            await detector.waitForPendingGeometry()
            defer { detector.stop() }
            return (detector.geographicContext, detector.zones.first { $0.context == .restaurant }?.radius)
        }
        let rural = await context(neighbors: [])
        #expect(rural.0 == .restaurant)
        #expect(rural.1 == 210)

        let town = await context(neighbors: (1...4).map { place(.store, metersEast: 150 + Double($0) * 40) })
        #expect(town.0 == .traveling)
        #expect(town.1 == 70)
    }

    @Test func disabledContextYieldsItsGroundToTheNextClosest() async {
        let detector = detector()
        deliver(0)
        detector.start()
        provider.requests[0](.success([place(.nightlife, metersEast: 0), place(.restaurant, metersEast: 20)]))
        await detector.waitForPendingGeometry()
        #expect(detector.geographicContext == .nightlife)
        #expect(detector.candidateContext == .nightlife)

        detector.setContext(.nightlife, enabled: false)
        #expect(detector.candidateContext == nil)
        await detector.waitForPendingGeometry()
        #expect(detector.geographicContext == .restaurant)
        #expect(detector.zones.map(\.context) == [.restaurant])
        #expect(detector.snapshot?.regions.contains { $0.context == .nightlife } == false)
        for time in stride(from: 5.0, through: 30.0, by: 5) { deliver(time) }
        #expect(detector.confirmedContext == .restaurant)
        #expect(self.detector().disabledContexts == [.nightlife])

        detector.setContext(.nightlife, enabled: true)
        await detector.waitForPendingGeometry()
        #expect(detector.geographicContext == .nightlife)
        #expect(provider.requests.count == 1)
        #expect(self.detector().disabledContexts.isEmpty)
        detector.stop()
    }

    @Test func disabledContextSilencesCustomPlacesWithoutDeletingThem() async throws {
        let home = try #require(CustomPlace(name: "Home", latitude: 0, longitude: 0, contextKey: "home"))
        let detector = detector()
        detector.addCustomPlace(home)
        detector.setContext(.home, enabled: false)
        deliver(0)
        detector.start()
        provider.requests[0](.success([]))
        await detector.waitForPendingGeometry()
        #expect(detector.geographicContext == .traveling)
        #expect(detector.customPlaces == [home])
        detector.setContext(.home, enabled: true)
        await detector.waitForPendingGeometry()
        #expect(detector.geographicContext == .home)
        detector.stop()
    }

    @Test func disabledWeatherNeitherScoresNorDampsPlaces() async {
        let weather = Weather()
        let detector = ContextDetector(poiProvider: provider, store: store, weatherProvider: weather)
        detector.now = { self.clock }
        detector.calendar = midday
        deliver(0)
        detector.start()
        weather.requests[0](.rainy)
        provider.requests[0](.success([place(.park, metersEast: 0)]))
        await detector.waitForPendingGeometry()
        #expect(detector.contextScores[.rainy] == ContextClassifier.weatherScore)
        let damped = detector.contextScores[.park] ?? 0

        detector.setContext(.rainy, enabled: false)
        await detector.waitForPendingGeometry()
        #expect(detector.contextScores[.rainy] == nil)
        #expect(detector.contextScores[.park] ?? 0 > damped)
        detector.stop()
    }

    @Test func fallbackContextsCannotBeDisabled() {
        let detector = detector()
        for context in [MusicContext.traveling, .all] {
            detector.setContext(context, enabled: false)
        }
        #expect(detector.disabledContexts.isEmpty)
    }

    /// A detector that has seen `places` and `weather` from the origin.
    private func observing(_ places: [MKMapItem], weather condition: ContextClassifier.Condition? = nil,
                           speed: Double = 0, tiredOf indebted: MusicContext? = nil, calendar: Calendar? = nil,
                           custom: CustomPlace? = nil) async -> ContextDetector {
        let weather = Weather()
        let detector = ContextDetector(poiProvider: provider, initialContext: indebted ?? .all, store: Store(),
                                       weatherProvider: weather)
        detector.now = { self.clock }
        detector.calendar = calendar ?? midday
        if let custom { detector.addCustomPlace(custom) }
        clock = Date(timeIntervalSince1970: 1_000)
        if indebted != nil {
            detector.setVarietyEnabled(true)
            detector.tickDebt(isMoving: true)
            clock.addTimeInterval(ContextDetector.defaultDebtAccumulationDuration)
            detector.tickDebt(isMoving: true)
        }
        deliver(clock.timeIntervalSince1970 - 1_000, speed: speed)
        detector.start()
        weather.requests.first?(condition)
        provider.requests.last?(.success(places))
        await detector.waitForPendingGeometry()
        return detector
    }

    /// Distant gyms that keep nearby places at their unwidened radius and score nothing at the origin.
    private var crowd: [MKMapItem] {
        (0..<4).map { place(.fitnessCenter, metersEast: 200, metersNorth: Double($0) * 10) }
    }

    private func winner(_ detector: ContextDetector) -> MusicContext? {
        ContextClassifier.winner(of: detector.contextScores)
    }

    private var closeCall: [MKMapItem] {
        [place(.store, metersEast: 30), place(.nightlife, metersEast: 115)] + crowd
    }

    @Test func lateNightSettlesACloseCall() async {
        let day = await observing(closeCall)
        #expect(winner(day) == .store)
        #expect(day.musicReason == "Location")
        day.stop()

        let night = await observing(closeCall, calendar: .fixed(hoursFromGMT: -2))
        #expect(night.geographicContext == .store)
        #expect(night.candidateContext == .nightlife)
        #expect(night.musicReason == "Time of day")
        #expect(!night.weatherInfluencesMusic)
        night.stop()

        let atTheCounter = await observing([place(.store, metersEast: 5), place(.nightlife, metersEast: 130)] + crowd,
                                           calendar: .fixed(hoursFromGMT: -2))
        #expect(winner(atTheCounter) == .store)
        atTheCounter.stop()
    }

    @Test func timeOfDayYieldsToCustomPlacesAndSpeed() async throws {
        let night = Calendar.fixed(hoursFromGMT: -2)
        let shop = try #require(CustomPlace(name: "Shop", latitude: 0, longitude: 75 / 111_195,
                                            contextKey: "store", radius: 100))
        let custom = await observing([place(.nightlife, metersEast: 120)] + crowd, calendar: night, custom: shop)
        #expect(winner(custom) == .store)
        #expect(custom.musicReason == "Location")
        custom.stop()

        let driving = await observing(closeCall, speed: 30, calendar: night)
        #expect(driving.candidateContext == .driving)
        #expect(driving.musicReason == "High-speed travel")
        driving.stop()
    }

    @Test func aNewPeriodIsNoticedWhileStandingStillAndStillNeedsDwell() async {
        // 22:00 falls 200 seconds after the first fix.
        let detector = await observing(closeCall, calendar: .fixed(hoursFromGMT: -2, minutes: -20))
        #expect(detector.musicReason == "Location")
        deliver(200)
        #expect(detector.musicReason == "Time of day")
        for time in stride(from: 205.0, through: 225.0, by: 5) { deliver(time) }
        #expect(detector.confirmedContext == .all)
        deliver(230)
        #expect(detector.confirmedContext == .nightlife)
        #expect(provider.requests.count == 1)
        detector.stop()
    }

    @Test func hidingThePlaceYouAreInKeepsTheMusicUntilTheNextIsConfirmed() async throws {
        let detector = detector()
        deliver(0)
        detector.start()
        provider.requests[0](.success([place(.park, metersEast: 0), place(.restaurant, metersEast: 20)]))
        await detector.waitForPendingGeometry()
        for time in stride(from: 5.0, through: 30.0, by: 5) { deliver(time) }
        #expect(detector.confirmedContext == .park)

        let park = try #require(detector.zones.first { $0.context == .park })
        detector.hide(park)
        #expect(!detector.zones.contains { $0.id == park.id })
        await detector.waitForPendingGeometry()
        #expect(detector.geographicContext == .restaurant)
        #expect(detector.zones.map(\.context) == [.restaurant])
        #expect(detector.confirmedContext == .park)
        for time in stride(from: 35.0, through: 115.0, by: 5) { deliver(time) }
        #expect(detector.confirmedContext == .park)
        deliver(120)
        #expect(detector.confirmedContext == .restaurant)
        #expect(self.detector().hiddenPlaces == [HiddenPlace(park)])

        detector.unhidePlace(id: park.id)
        await detector.waitForPendingGeometry()
        #expect(detector.geographicContext == .park)
        #expect(self.detector().hiddenPlaces.isEmpty)
        #expect(provider.requests.count == 1)
        detector.stop()
    }

    @Test func customPlacesCannotBeHidden() async throws {
        let detector = await observing([], custom: try #require(CustomPlace(name: "Home", latitude: 0, longitude: 0,
                                                                            contextKey: "home")))
        let home = try #require(detector.zones.first)
        detector.hide(home)
        await detector.waitForPendingGeometry()
        #expect(detector.hiddenPlaces.isEmpty)
        #expect(detector.zones.map(\.name) == ["Home"])
        detector.stop()
    }

    @Test func unreadableHiddenPlacesAreKeptAside() {
        let key = ContextDetector.hiddenPlacesDefaultsKey
        let broken = Data("broken".utf8)
        store.values[key] = broken
        let detector = detector()
        #expect(detector.hiddenPlaces.isEmpty)
        #expect(store.data(forKey: key) == broken)
        detector.hide(.init(id: "poi-1", name: "Rosa's", coordinate: .init(latitude: 0, longitude: 0),
                            context: .restaurant, radius: 70, score: 0))
        #expect(self.detector().hiddenPlaces.map(\.id) == ["poi-1"])
        #expect(store.values.contains { $0.key.hasPrefix("\(key).unreadable.") && $0.value as? Data == broken })
    }

    @Test func largerContextOutscoresACloserCommonPlace() async {
        let detector = await observing([place(.restaurant, metersEast: 50), place(.park, metersEast: 150)])
        #expect(detector.geographicContext == .park)
        #expect(detector.contextScores[.park] ?? 0 > detector.contextScores[.restaurant] ?? 0)
        detector.stop()
    }

    @Test func nightlifeBeatsItsNeighborsOnlyUpClose() async {
        let neighbors = [place(.restaurant, metersEast: 10), place(.hotel, metersEast: 60)] + crowd
        let atTheDoor = await observing([place(.nightlife, metersEast: 10)] + neighbors)
        #expect(atTheDoor.geographicContext == .nightlife)
        atTheDoor.stop()
        let downTheStreet = await observing([place(.nightlife, metersEast: 100)] + neighbors)
        #expect(downTheStreet.geographicContext == .city)
        downTheStreet.stop()
    }

    @Test func trailsAndMarinasStartTheirOwnContextInsideAPark() async {
        for (category, context) in [(MKPointOfInterestCategory.marina, MusicContext.water), (.hiking, .mountain)] {
            let detector = await observing([place(category, metersEast: 0), place(.park, metersEast: 60)])
            #expect(detector.geographicContext == context)
            detector.stop()
        }
    }

    @Test func debtHandsGroundToACompetitorButNeverToNothing() async {
        let detector = await observing([place(.restaurant, metersEast: 10), place(.store, metersEast: 40)] + crowd,
                                       tiredOf: .restaurant)
        #expect(detector.geographicContext == .restaurant)
        #expect(winner(detector) == .store)
        #expect(detector.musicReason == "Variety")
        #expect(!detector.weatherInfluencesMusic)
        detector.stop()

        let alone = await observing([place(.restaurant, metersEast: 10)], tiredOf: .restaurant)
        #expect(winner(alone) == .restaurant)
        alone.stop()
    }

    @Test func indoorPlacesSurviveWeather() async {
        for (category, condition) in [(MKPointOfInterestCategory.fitnessCenter, ContextClassifier.Condition.rainy),
                                      (.restaurant, .snowy)] {
            let detector = await observing([place(category, metersEast: 5)], weather: condition)
            #expect(winner(detector) == ContextClassifier.context(for: category))
            #expect(detector.contextScores[condition == .rainy ? .rainy : .snowy] == ContextClassifier.weatherScore)
            #expect(!detector.weatherInfluencesMusic)
            detector.stop()
        }
    }

    @Test func weatherTakesOpenAndWeaklyClaimedGround() async {
        for (condition, context) in [(ContextClassifier.Condition.rainy, MusicContext.rainy), (.snowy, .snowy)] {
            let detector = await observing([], weather: condition)
            #expect(detector.candidateContext == context)
            #expect(detector.weatherInfluencesMusic)
            #expect(detector.zones.isEmpty)
            detector.stop()
            #expect(!detector.weatherInfluencesMusic)
        }
        let edge = await observing([place(.restaurant, metersEast: 50)] + crowd, weather: .rainy)
        #expect(edge.geographicContext == .restaurant)
        #expect(edge.candidateContext == .rainy)
        #expect(edge.contextScores[.restaurant] ?? 0 > 0)
        edge.stop()
    }

    @Test func rainDampsOpenAirPlacesWithoutErasingTheOneYouAreIn() async {
        let clear = await observing([place(.beach, metersEast: 300)], weather: .clear)
        #expect(clear.candidateContext == .beach)
        let dry = clear.contextScores[.beach] ?? 0
        clear.stop()
        let wet = await observing([place(.beach, metersEast: 300)], weather: .rainy)
        #expect(wet.candidateContext == .rainy)
        #expect(wet.contextScores[.beach] ?? 0 < dry)
        wet.stop()
        let near = await observing([place(.beach, metersEast: 100)], weather: .rainy)
        #expect(near.candidateContext == .beach)
        near.stop()
    }

    @Test func rainAccumulatesDebtLikeAnyOtherContext() async {
        let places = [place(.restaurant, metersEast: 30)] + crowd
        let fresh = await observing(places, weather: .rainy)
        #expect(winner(fresh) == .rainy)
        fresh.stop()
        let tired = await observing(places, weather: .rainy, tiredOf: .rainy)
        #expect(winner(tired) == .restaurant)
        #expect(tired.musicReason == "Variety")
        tired.stop()
    }

    @Test func speedChoosesDrivingOverPlacesAndWeather() async {
        for (speed, context) in [(15.0, MusicContext.beach), (16, .driving), (30, .driving)] {
            let detector = await observing([place(.beach, metersEast: 50)], weather: speed > 20 ? .rainy : .clear,
                                           speed: speed)
            #expect(detector.candidateContext == context)
            #expect(detector.geographicContext == .beach)
            #expect(detector.contextScores[.rainy] == nil)
            #expect(!detector.weatherInfluencesMusic)
            detector.stop()
        }
    }

    @Test func disabledDrivingTravelsInstead() async {
        let detector = await observing([place(.beach, metersEast: 50)], speed: 30)
        #expect(detector.candidateContext == .driving)
        detector.setContext(.driving, enabled: false)
        await detector.waitForPendingGeometry()
        #expect(detector.candidateContext == .traveling)
        detector.setContext(.driving, enabled: true)
        deliver(5, speed: 30)
        #expect(detector.candidateContext == .driving)
        detector.stop()
    }

    @Test func streetsAndTownsAreOfferedOnlyWithACustomPlace() throws {
        let detector = detector()
        #expect(detector.switchableContexts.contains(.driving))
        #expect(!detector.switchableContexts.contains(.street))
        #expect(!detector.switchableContexts.contains(.town))
        let square = try #require(CustomPlace(name: "Square", latitude: 0, longitude: 0, contextKey: "town"))
        detector.addCustomPlace(square)
        #expect(detector.switchableContexts.contains(.town))
        #expect(!detector.switchableContexts.contains(.street))
        detector.removeCustomPlace(id: square.id)
        #expect(!detector.switchableContexts.contains(.town))
    }

    @Test func customPlacesKeepTheirChosenRadius() async throws {
        let detector = detector()
        detector.addCustomPlace(try #require(CustomPlace(name: "Farm", latitude: 0, longitude: 0,
                                                         contextKey: "home", radius: 100)))
        deliver(0)
        detector.start()
        provider.requests[0](.success([]))
        await detector.waitForPendingGeometry()
        #expect(detector.zones.map(\.radius) == [100])
        detector.stop()
    }

    @Test func longLocationGapDoesNotCountAsDwell() async {
        let detector = detector()
        deliver(0)
        detector.start()
        provider.requests[0](.success([]))
        await detector.waitForPendingGeometry()
        deliver(5)
        deliver(10)
        deliver(50)
        #expect(detector.confirmedContext == .all)
        #expect(detector.candidateSince == clock)
        detector.stop()
    }

    @Test func customPlaceOwnsItsGroundPersistsAndStillNeedsDwell() async throws {
        let home = try #require(CustomPlace(name: "Home", latitude: 0, longitude: 0, contextKey: "home"))
        let detector = detector()
        deliver(0)
        detector.start()
        provider.requests[0](.success([]))
        await detector.waitForPendingGeometry()
        #expect(detector.geographicContext == .traveling)

        detector.addCustomPlace(home)
        await detector.waitForPendingGeometry()
        #expect(detector.geographicContext == .home)
        #expect(detector.zones.map(\.name) == ["Home"])
        #expect(detector.confirmedContext == .all)
        #expect(provider.requests.count == 1)
        for time in stride(from: 5.0, through: 25.0, by: 5) { deliver(time) }
        #expect(detector.confirmedContext == .all)
        deliver(30)
        #expect(detector.confirmedContext == .home)

        // A modifier or unknown tag in storage is ignored rather than drawn.
        let weather = try #require(CustomPlace(name: "Sky", latitude: 0, longitude: 0, contextKey: "rainy"))
        detector.addCustomPlace(weather)
        await detector.waitForPendingGeometry()
        #expect(detector.zones.map(\.name) == ["Home"])
        detector.stop()

        let restored = self.detector()
        #expect(restored.customPlaces == [home, weather])
        restored.removeCustomPlace(id: home.id)
        #expect(self.detector().customPlaces == [weather])
    }

    @Test func customPlaceWaitsForFreshSearchedCoverage() async throws {
        let home = try #require(CustomPlace(name: "Home", latitude: 0, longitude: 0, contextKey: "home"))
        let detector = detector()
        deliver(0)
        detector.start()
        // Nothing has been searched yet, so there is no coverage to redraw.
        detector.addCustomPlace(home)
        await detector.waitForPendingGeometry()
        #expect(detector.snapshot == nil)
        #expect(detector.zones.isEmpty)

        provider.requests[0](.success([]))
        await detector.waitForPendingGeometry()
        #expect(detector.zones.map(\.name) == ["Home"])
        #expect(detector.snapshot?.generatedAt == Date(timeIntervalSince1970: 1_000))

        // An expired search cannot lend its age to a replacement snapshot.
        clock = Date(timeIntervalSince1970: 1_000 + 601)
        detector.removeCustomPlace(id: home.id)
        await detector.waitForPendingGeometry()
        #expect(detector.zones.map(\.name) == ["Home"])
        #expect(detector.snapshot?.generatedAt == Date(timeIntervalSince1970: 1_000))
        #expect(!detector.canSwitchNow)
        detector.stop()
    }

    @Test func customPlaceWorksWhileSearchesFail() async throws {
        let home = try #require(CustomPlace(name: "Home", latitude: 0, longitude: 0, contextKey: "home"))
        let detector = detector()
        detector.addCustomPlace(home)
        deliver(0)
        detector.start()
        provider.requests[0](.failure(CLError(.network)))
        await detector.waitForPendingGeometry()
        #expect(detector.searchError != nil)
        #expect(detector.zones.map(\.name) == ["Home"])
        #expect(detector.geographicContext == .home)
        #expect(detector.snapshot?.regions.allSatisfy { $0.context == .home } == true)
        for time in stride(from: 5.0, through: 25.0, by: 5) { deliver(time) }
        #expect(detector.confirmedContext == .all)
        deliver(30)
        #expect(detector.confirmedContext == .home)

        // Outside the place, unsearched ground stays unknown rather than Traveling.
        detector.removeCustomPlace(id: home.id)
        let park = try #require(CustomPlace(name: "Park", latitude: 0.002, longitude: 0, contextKey: "park"))
        detector.addCustomPlace(park)
        await detector.waitForPendingGeometry()
        #expect(detector.zones.map(\.name) == ["Park"])
        for time in stride(from: 35.0, through: 300.0, by: 5) { deliver(time) }
        #expect(detector.geographicContext == nil)
        #expect(detector.confirmedContext == .home)
        #expect(detector.status == "Nearby zones unavailable. Keeping the current music.")

        // A successful search replaces the stand-in with the full picture.
        let index = provider.requests.count - 1
        provider.requests[index](.success([]))
        await detector.waitForPendingGeometry()
        #expect(detector.geographicContext == .traveling)
        detector.stop()
    }

    @Test func siteBudgetKeepsCustomPlacesAndNearestPOIs() async throws {
        var parks: [MKMapItem] = []
        for row in -9..<9 {
            for column in -9..<9 {
                let item = MKMapItem(placemark: MKPlacemark(coordinate:
                    .init(latitude: Double(row) * 20 / 111_195, longitude: Double(column) * 20 / 111_195)))
                item.name = "Park \(row),\(column)"
                item.pointOfInterestCategory = .park
                parks.append(item)
            }
        }
        #expect(parks.count > ContextZoneGeometry.maximumSites)
        let home = try #require(CustomPlace(name: "Home", latitude: 0, longitude: 0, contextKey: "home"))
        let detector = detector()
        detector.addCustomPlace(home)
        deliver(0)
        detector.start()
        provider.requests[0](.success(parks))
        await detector.waitForPendingGeometry()
        #expect(detector.searchError == nil)
        #expect(detector.zones.count == ContextZoneGeometry.maximumSites)
        #expect(detector.zones.contains { $0.name == "Home" })
        #expect(detector.zones.contains { $0.name == "Park 0,0" })
        #expect(!detector.zones.contains { $0.name == "Park -9,-9" })
        detector.stop()
    }

    @Test func customPlaceValidation() throws {
        try FeatureChecks.run()
    }

    @Test func projectionWrapsAntimeridianAndRoundTripsHighLatitudes() {
        for latitude in [0.0, 60, 84] {
            let projection = ZoneProjection(latitude: latitude, longitude: 179.999)
            let point = projection.point(latitude: latitude + 0.001, longitude: -179.999)
            #expect(abs(point.x) < 225)
            #expect(abs(point.y - 111.195) < 0.01)
            let coordinate = projection.coordinate(point)
            #expect(abs(coordinate.latitude - latitude - 0.001) < 1e-8)
            #expect(abs(coordinate.longitude + 179.999) < 1e-8)
        }
    }
}
