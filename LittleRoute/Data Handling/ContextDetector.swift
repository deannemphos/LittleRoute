import Foundation
import CoreLocation
import MapKit
import Observation
import os

protocol KeyValueStoring {
    func data(forKey defaultName: String) -> Data?
    func double(forKey defaultName: String) -> Double
    func set(_ value: Any?, forKey defaultName: String)
    func removeObject(forKey defaultName: String)
}

extension UserDefaults: KeyValueStoring {}

@MainActor
@Observable
final class ContextDetector {
    let minimumSearchInterval: TimeInterval
    let minimumSearchDisplacement: CLLocationDistance
    var dwellDuration: TimeInterval { transition.dwell }
    let searchRadius: CLLocationDistance
    let debtAccumulationDuration: TimeInterval
    let switchBufferDuration: TimeInterval
    let maximumRestoreAge: TimeInterval
    nonisolated static let defaultDebtAccumulationDuration: TimeInterval = 480
    nonisolated static let debtAccumulationDefaultsKey = "contextDebtAccumulationDuration"
    nonisolated static let defaultMaximumRestoreAge: TimeInterval = 6 * 60 * 60
    nonisolated static let stateDefaultsKey = "contextDetectorState"
    nonisolated static let varietyDefaultsKey = "contextVarietyEnabled"
    nonisolated static let persistedStateVersion = 2
    nonisolated static let customPlacesDefaultsKey = "customPlaces"
    nonisolated static let hiddenPlacesDefaultsKey = "hiddenPlaces"
    // Weather, All, Driving and Traveling cannot be places.
    nonisolated static let customPlaceContexts: [MusicContext] = MusicContext.allCases.filter {
        !Set<MusicContext>([.all, .rainy, .snowy, .traveling, .driving]).contains($0)
    }
    nonisolated static let disabledContextsDefaultsKey = "disabledContexts"
    // Traveling is the fallback, so it cannot be turned off.
    nonisolated static let disableableContexts: [MusicContext] = MusicContext.allCases.filter {
        customPlaceContexts.contains($0) || [.rainy, .snowy, .driving].contains($0)
    }
    // Nothing on the map identifies these, so only a custom place can start them.
    nonisolated static let unmappedContexts: Set<MusicContext> = [.street, .town]
    private let coreRadius: Double = 370
    private let cacheLifetime: TimeInterval = 600

    private(set) var confirmedContext: MusicContext
    private(set) var geographicContext: MusicContext?
    private(set) var zones: [ContextClassifier.Zone] = []
    private(set) var snapshot: ContextZoneSnapshot?
    private(set) var contextScores: [MusicContext: Double] = [:]
    private(set) var latestWeather: ContextClassifier.Condition?
    private(set) var debts: [MusicContext: Double] = [:]
    private(set) var varietyEnabled: Bool
    private(set) var isSearching = false
    private(set) var status = "Waiting for a reliable location."
    private(set) var musicReason = "Location"
    private(set) var searchError: String?
    private(set) var weatherStatus: String?
    private(set) var boundaryDistance: Double?
    private(set) var bufferedContext: MusicContext?
    private(set) var bufferExpiry: Date?
    private(set) var customPlaces: [CustomPlace] = []
    private(set) var hiddenPlaces: [HiddenPlace] = []
    private(set) var disabledContexts: Set<MusicContext> = []
    private var weatherChangedWinner = false
    private var transition: ContextTransitionState

    var candidateContext: MusicContext? { transition.candidate.flatMap(MusicContext.init(storageKey:)) }
    var switchableContexts: [MusicContext] {
        Self.disableableContexts.filter { context in
            !Self.unmappedContexts.contains(context) || customPlaces.contains { $0.contextKey == context.storageKey }
        }
    }
    var weatherInfluencesMusic: Bool {
        weatherChangedWinner || confirmedContext == .rainy || confirmedContext == .snowy
    }
    var candidateSince: Date? { transition.candidateSince }
    var canSwitchNow: Bool {
        candidateContext != nil && poiProvider?.currentLocation.map(isUsable) == true &&
            (snapshot.map { now().timeIntervalSince($0.generatedAt) < cacheLifetime } == true || highSpeed)
    }

    @ObservationIgnored var now: () -> Date = Date.init
    @ObservationIgnored var calendar = Calendar.autoupdatingCurrent
    @ObservationIgnored var onContextChange: ((MusicContext) -> Void)?
    @ObservationIgnored private weak var poiProvider: (any POIProviding)?
    @ObservationIgnored private let weatherProvider: (any WeatherProviding)?
    @ObservationIgnored private let store: any KeyValueStoring
    /// Saved hidden places that could not be decoded. Saving moves them aside instead of over them.
    @ObservationIgnored private var unreadableHiddenPlaces: Data?
    @ObservationIgnored private var running = false
    @ObservationIgnored private var restored = false
    @ObservationIgnored private var lastSearchStarted: Date?
    @ObservationIgnored private var lastSearchLocation: CLLocation?
    @ObservationIgnored private var lastSearchSucceeded: Date?
    @ObservationIgnored private var lastValidLocation: CLLocation?
    @ObservationIgnored private var lastProcessedFix: Date?
    @ObservationIgnored private var lastSpeedLocation: CLLocation?
    @ObservationIgnored private var lastDebtTick: Date?
    @ObservationIgnored private var lastSavedAt: Date?
    @ObservationIgnored private var debtChanged = false
    @ObservationIgnored private var weatherLocation: CLLocation?
    @ObservationIgnored private var weatherRequestedAt: Date?
    @ObservationIgnored private var weatherGeneration = 0
    @ObservationIgnored private var projection: ZoneProjection?
    @ObservationIgnored private var requestGeneration = 0
    @ObservationIgnored private var geometryGeneration = 0
    private(set) var pendingRefresh = false
    @ObservationIgnored private var expiryTask: Task<Void, Never>?
    @ObservationIgnored private var nextSearchAttempt = Date.distantPast
    @ObservationIgnored private var searchFailures = 0
    @ObservationIgnored private var highSpeed = false
    @ObservationIgnored private var lastDebtFreeWinner: MusicContext?
    @ObservationIgnored private var geometryWorker: Task<(ContextZoneGeometry, [String: [ContextZoneGeometry.Point]]), Error>?
    @ObservationIgnored private var geometryTask: Task<Void, Never>?
    @ObservationIgnored private var cache: [CachedRegion] = []
    @ObservationIgnored private var publishedSources: [GeometrySource] = []
    @ObservationIgnored private var publishedBounds: ContextZoneGeometry.Bounds?
    private var customOnlyGeometry: Bool { snapshot?.knownOnly == true }

    private struct GeometrySource: Equatable {
        let id: String
        let latitude: Double
        let longitude: Double
        let context: String
        let radius: Double
    }

    private struct CachedRegion {
        let location: CLLocation
        let fetchedAt: Date
        let zones: [ContextClassifier.Zone]
    }

    init(poiProvider: any POIProviding, initialContext: MusicContext = .all,
         minimumSearchInterval: TimeInterval = 10,
         minimumSearchDisplacement: CLLocationDistance = 250,
         dwellDuration: TimeInterval = 30,
         searchRadius: CLLocationDistance = ContextClassifier.searchRadius + 540,
         debtAccumulationDuration: TimeInterval? = nil,
         switchBufferDuration: TimeInterval = 180,
         maximumRestoreAge: TimeInterval = ContextDetector.defaultMaximumRestoreAge,
         minimumResidenceDuration: TimeInterval = 90,
         maximumEvidenceGap: TimeInterval = 15,
         minimumEvidenceSamples: Int = 3,
         varietyEnabled: Bool = false,
         store: any KeyValueStoring = UserDefaults.standard,
         weatherProvider: (any WeatherProviding)?) {
        self.poiProvider = poiProvider
        self.confirmedContext = initialContext
        self.minimumSearchInterval = minimumSearchInterval
        self.minimumSearchDisplacement = minimumSearchDisplacement
        self.searchRadius = searchRadius
        let storedDuration = store.double(forKey: Self.debtAccumulationDefaultsKey)
        let duration = debtAccumulationDuration ?? (storedDuration > 0 ? storedDuration : Self.defaultDebtAccumulationDuration)
        self.debtAccumulationDuration = duration > 0 ? duration : Self.defaultDebtAccumulationDuration
        self.switchBufferDuration = switchBufferDuration
        self.maximumRestoreAge = maximumRestoreAge
        self.varietyEnabled = store.data(forKey: Self.varietyDefaultsKey)
            .flatMap { try? JSONDecoder().decode(Bool.self, from: $0) } ?? varietyEnabled
        self.store = store
        self.weatherProvider = weatherProvider
        transition = ContextTransitionState(dwell: dwellDuration, residence: minimumResidenceDuration,
                                            maximumGap: maximumEvidenceGap, minimumSamples: minimumEvidenceSamples)
        // Custom places never expire.
        if let data = store.data(forKey: Self.customPlacesDefaultsKey),
           let places = try? JSONDecoder().decode([CustomPlace].self, from: data) {
            customPlaces = places
        }
        if let data = store.data(forKey: Self.hiddenPlacesDefaultsKey) {
            do {
                hiddenPlaces = try JSONDecoder().decode([HiddenPlace].self, from: data)
            } catch {
                unreadableHiddenPlaces = data
                Log.context.error("Hidden places unreadable; keeping them aside")
            }
        }
        if let data = store.data(forKey: Self.disabledContextsDefaultsKey),
           let keys = try? JSONDecoder().decode([String].self, from: data) {
            disabledContexts = Set(keys.compactMap(MusicContext.init(storageKey:)))
                .intersection(Self.disableableContexts)
        }
    }

    func setContext(_ context: MusicContext, enabled: Bool) {
        guard Self.disableableContexts.contains(context), disabledContexts.contains(context) == enabled else { return }
        if enabled {
            disabledContexts.remove(context)
        } else {
            disabledContexts.insert(context)
            if candidateContext == context { transition.resetCandidate() }
            if bufferedContext == context {
                clearBuffer()
                persistState()
            }
        }
        store.set(try? JSONEncoder().encode(disabledContexts.map(\.storageKey).sorted()),
                  forKey: Self.disabledContextsDefaultsKey)
        lastProcessedFix = nil
        redrawZones()
    }

    func addCustomPlace(_ place: CustomPlace) {
        customPlaces.append(place)
        customPlacesChanged()
    }

    func updateCustomPlace(_ place: CustomPlace) {
        guard place.isValid, let index = customPlaces.firstIndex(where: { $0.id == place.id }),
              customPlaces[index] != place else { return }
        customPlaces[index] = place
        customPlacesChanged()
    }

    func removeCustomPlace(id: CustomPlace.ID) {
        customPlaces.removeAll { $0.id == id }
        customPlacesChanged()
    }

    private func customPlacesChanged() {
        do {
            store.set(try JSONEncoder().encode(customPlaces), forKey: Self.customPlacesDefaultsKey)
        } catch {
            Log.context.error("Custom places could not be saved")
        }
        redrawZones()
    }

    func hide(_ zone: ContextClassifier.Zone) {
        guard !zone.isCustom, !isHidden(zone) else { return }
        let place = HiddenPlace(zone)
        hiddenPlaces.append(place)
        zones.removeAll(where: place.matches)
        hiddenPlacesChanged()
    }

    func unhidePlace(id: HiddenPlace.ID) {
        guard hiddenPlaces.contains(where: { $0.id == id }) else { return }
        hiddenPlaces.removeAll { $0.id == id }
        hiddenPlacesChanged()
    }

    private func isHidden(_ zone: ContextClassifier.Zone) -> Bool {
        hiddenPlaces.contains { $0.matches(zone) }
    }

    private func hiddenPlacesChanged() {
        do {
            let data = try JSONEncoder().encode(hiddenPlaces)
            if let unreadableHiddenPlaces {
                store.set(unreadableHiddenPlaces,
                          forKey: "\(Self.hiddenPlacesDefaultsKey).unreadable.\(UUID().uuidString)")
                self.unreadableHiddenPlaces = nil
            }
            store.set(data, forKey: Self.hiddenPlacesDefaultsKey)
        } catch {
            Log.context.error("Hidden places could not be saved")
        }
        redrawZones()
    }

    private func redrawZones() {
        // Redraw now if the last search is still recent. Otherwise the next search includes the change.
        guard running else { return }
        if let location = lastSearchLocation, let searchedAt = lastSearchSucceeded,
           now().timeIntervalSince(searchedAt) < cacheLifetime {
            rebuildGeometry(around: location, searchedAt: searchedAt)
        } else if customOnlyGeometry || searchFailures > 0, let location = lastValidLocation {
            rebuildGeometry(around: location, searchedAt: now(), customOnly: true)
        }
    }

    func start() {
        guard !running else { return }
        running = true
        if !restored {
            restored = true
            restoreState()
        }
        poiProvider?.onLocationUpdate = { [weak self] _ in self?.evaluate() }
        evaluate()
    }

    func stop() {
        if debtChanged { persistState() }
        running = false
        expiryTask?.cancel()
        expiryTask = nil
        requestGeneration += 1
        geometryGeneration += 1
        poiProvider?.onLocationUpdate = nil
        poiProvider?.cancelSearch()
        geometryWorker?.cancel()
        geometryTask?.cancel()
        geometryWorker = nil
        geometryTask = nil
        weatherGeneration += 1
        weatherProvider?.cancel()
        weatherLocation = nil
        weatherRequestedAt = nil
        latestWeather = nil
        weatherStatus = nil
        lastValidLocation = nil
        lastProcessedFix = nil
        lastSpeedLocation = nil
        highSpeed = false
        lastSearchStarted = nil
        lastSearchSucceeded = nil
        lastSearchLocation = nil
        nextSearchAttempt = .distantPast
        searchFailures = 0
        searchError = nil
        geographicContext = nil
        boundaryDistance = nil
        contextScores = [:]
        weatherChangedWinner = false
        snapshot = nil
        zones = []
        cache = []
        projection = nil
        publishedSources = []
        publishedBounds = nil
        isSearching = false
        pendingRefresh = false
        transition.resetCandidate()
    }

    func setDwell(_ seconds: TimeInterval) {
        transition.setDwell(seconds)
    }

    func setVarietyEnabled(_ enabled: Bool) {
        guard varietyEnabled != enabled else { return }
        varietyEnabled = enabled
        saveVariety()
        debts = [:]
        lastDebtTick = nil
        clearBuffer()
        transition.resetCandidate()
        status = enabled ? "Variety enabled. Changes still need stable evidence." : "Stable mode. Following geographic zones."
        persistState()
    }

    /// Refreshes places without changing playback. Shares the search rate limit.
    func refreshNow() {
        guard running, !isSearching, !pendingRefresh else { return }
        pendingRefresh = true
        status = "Refresh queued; keeping the current music."
        evaluate()
    }

    func switchNow() {
        guard canSwitchNow, let candidate = candidateContext else {
            status = "A reliable candidate is needed before switching."
            return
        }
        clearBuffer()
        confirm(candidate, debtFreeWinner: lastDebtFreeWinner)
    }

    func waitForPendingGeometry() async {
        await geometryTask?.value
    }

    private func isUsable(_ location: CLLocation) -> Bool {
        let age = now().timeIntervalSince(location.timestamp)
        return CLLocationCoordinate2DIsValid(location.coordinate) &&
            abs(location.coordinate.latitude) < 85 &&
            location.horizontalAccuracy.isFinite && location.horizontalAccuracy >= 0 &&
            location.horizontalAccuracy <= 50 && age >= -1 && age <= 15
    }

    private func evaluate() {
        guard running, let provider = poiProvider, let location = provider.currentLocation,
              isUsable(location) else {
            transition.resetCandidate()
            status = "Location uncertain. Keeping the current music."
            return
        }
        if let previous = lastValidLocation, location.timestamp < previous.timestamp { return }
        lastValidLocation = location
        apply(location)
        let clock = now()
        let moved = lastSearchLocation.map { location.distance(from: $0) >= minimumSearchDisplacement } ?? true
        let covered = snapshot.map {
            !$0.knownOnly && clock.timeIntervalSince($0.generatedAt) < cacheLifetime &&
            $0.covers(location, margin: min(50, ($0.geometry.bounds.maxX - $0.geometry.bounds.minX) / 4))
        } ?? false
        guard pendingRefresh || moved || !covered else { return }
        guard !isSearching, clock >= nextSearchAttempt,
              lastSearchStarted.map({ clock.timeIntervalSince($0) >= minimumSearchInterval }) ?? true else { return }
        isSearching = true
        pendingRefresh = false
        lastSearchStarted = clock
        requestGeneration += 1
        let generation = requestGeneration
        let interval = Log.poiSearch.beginInterval("POI Search", id: Log.poiSearch.makeSignpostID())
        provider.getPointsOfInterest(radius: searchRadius, filter: Array(ContextClassifier.categoryMap.keys)) { [weak self] result in
            Log.poiSearch.endInterval("POI Search", interval)
            guard let self, self.running, generation == self.requestGeneration else { return }
            self.isSearching = false
            switch result {
            case .success(let places):
                self.searchFailures = 0
                self.searchError = nil
                self.lastSearchLocation = location
                let searchedAt = self.now()
                self.lastSearchSucceeded = searchedAt
                self.scheduleExpiry()
                let discovered = ContextClassifier.zones(for: places, around: location)
                self.cache.removeAll { searchedAt.timeIntervalSince($0.fetchedAt) >= self.cacheLifetime ||
                    location.distance(from: $0.location) > 3_000 }
                self.cache.append(CachedRegion(location: location, fetchedAt: searchedAt, zones: discovered))
                if self.cache.count > 9 { self.cache.removeFirst(self.cache.count - 9) }
                self.rebuildGeometry(around: location, searchedAt: searchedAt)
            case .failure:
                self.searchFailures += 1
                self.nextSearchAttempt = self.now().addingTimeInterval(min(120, 10 * pow(2, Double(min(self.searchFailures - 1, 4)))))
                self.searchError = "Nearby zones could not be refreshed. Keeping available music and retrying."
                Log.context.error("Nearby zone search failed; retaining the previous snapshot")
                // Custom places need no search, so show them when there is no recent snapshot.
                let current = self.lastValidLocation ?? location
                let usable = self.snapshot.map {
                    self.now().timeIntervalSince($0.generatedAt) < self.cacheLifetime && $0.covers(current)
                } ?? false
                if !self.customPlaces.isEmpty, self.customOnlyGeometry || !usable {
                    self.lastSearchSucceeded = nil
                    self.rebuildGeometry(around: current, searchedAt: self.now(), customOnly: true)
                }
            }
        }
    }

    // Refreshes the zones even if the user stays still.
    private func scheduleExpiry() {
        expiryTask?.cancel()
        let lifetime = cacheLifetime
        expiryTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(lifetime), tolerance: .seconds(5)) }
            catch { return }
            self?.refreshNow()
        }
    }

    private func rebuildGeometry(around location: CLLocation, searchedAt: Date, customOnly: Bool = false) {
        if projection == nil || snapshot.map({ hypot($0.point(for: location).x, $0.point(for: location).y) > 5_000 }) == true {
            projection = ZoneProjection(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
        }
        guard let projection else { return }
        let center = projection.point(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
        // Only draw the area where every place in reach was searched.
        let radius = min(coreRadius, max(0, (searchRadius - ContextClassifier.searchRadius) / sqrt(2)) - 10)
        guard radius > 0 else {
            searchError = "The search area is too small to establish reliable zone boundaries."
            Log.context.error("Zone coverage is missing its influence halo")
            return
        }
        var records: [String: ContextClassifier.Zone] = [:]
        for region in cache where !customOnly {
            for zone in region.zones where !disabledContexts.contains(zone.context) && !isHidden(zone) {
                records[zone.id] = zone
            }
        }
        records = scaledByDensity(records, around: location, projection: projection)
        for place in customPlaces where place.isValid {
            guard let context = MusicContext(storageKey: place.contextKey),
                  Self.customPlaceContexts.contains(context), !disabledContexts.contains(context) else { continue }
            let distance = location.distance(from: CLLocation(latitude: place.latitude, longitude: place.longitude))
            let id = "custom-\(place.id.uuidString)"
            records[id] = ContextClassifier.Zone(
                id: id, name: place.name,
                coordinate: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude),
                context: context, radius: place.radius,
                score: max(0, 1 - distance / place.radius) * ContextClassifier.customSpecificity,
                isCustom: true)
        }
        let covered = records.values.compactMap { zone -> (zone: ContextClassifier.Zone, distance: Double)? in
            let point = projection.point(latitude: zone.coordinate.latitude, longitude: zone.coordinate.longitude)
            guard abs(point.x - center.x) <= radius + zone.radius,
                  abs(point.y - center.y) <= radius + zone.radius else { return nil }
            let site = CLLocation(latitude: zone.coordinate.latitude, longitude: zone.coordinate.longitude)
            return (zone, location.distance(from: site))
        }
        // The number of places is limited. Custom places come first, then the nearest others.
        let ranked = covered.sorted { a, b in
            if a.zone.isCustom != b.zone.isCustom { return a.zone.isCustom }
            return a.distance != b.distance ? a.distance < b.distance : a.zone.id < b.zone.id
        }
        let nearby = ranked.prefix(ContextZoneGeometry.maximumSites).map(\.zone).sorted { $0.id < $1.id }
        let sites = nearby.compactMap { zone -> ContextZoneGeometry.Site? in
            // Already scaled by density.
            guard let specificity = zone.isCustom ? ContextClassifier.customSpecificity
                    : ContextClassifier.profile(for: zone.context)?.specificity else { return nil }
            return .init(id: zone.id,
                         point: projection.point(latitude: zone.coordinate.latitude, longitude: zone.coordinate.longitude),
                         context: zone.context.storageKey, radius: zone.radius, specificity: specificity)
        }
        let bounds = ContextZoneGeometry.Bounds(minX: center.x - radius, minY: center.y - radius,
                                                maxX: center.x + radius, maxY: center.y + radius)
        let sources = nearby.map {
            GeometrySource(id: $0.id, latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude,
                           context: $0.context.storageKey, radius: $0.radius)
        }
        geometryGeneration += 1
        let generation = geometryGeneration
        geometryWorker?.cancel()
        geometryTask?.cancel()
        if let snapshot, snapshot.projection == projection, publishedBounds == bounds,
           snapshot.knownOnly == customOnly, publishedSources == sources {
            self.snapshot?.generatedAt = searchedAt
            zones = nearby
            if let current = lastValidLocation, isUsable(current) { apply(current) }
            return
        }
        let interval = Log.zoneGeometry.beginInterval("Build Zones", id: Log.zoneGeometry.makeSignpostID())
        let seed = ZoneIconLayout.seed(latitude: projection.latitude, longitude: projection.longitude)
        let worker = Task.detached(priority: .utility) {
            let geometry = try ContextZoneGeometry.build(sites: sites, bounds: bounds)
            return (geometry, try ZoneIconLayout.spots(in: geometry, seed: seed))
        }
        geometryWorker = worker
        geometryTask = Task { @MainActor [weak self] in
            defer { Log.zoneGeometry.endInterval("Build Zones", interval) }
            do {
                let (geometry, iconSpots) = try await worker.value
                guard let self, !Task.isCancelled, self.running, self.geometryGeneration == generation else { return }
                let previous = self.lastValidLocation.flatMap { location in
                    self.snapshot.flatMap { $0.geometry.context(at: $0.point(for: location)) }
                }
                // Dated from the search, not from now.
                let snapshot = ContextZoneSnapshot(geometry: geometry, projection: projection, generatedAt: searchedAt,
                                                   knownOnly: customOnly, iconSpots: iconSpots)
                self.snapshot = snapshot
                self.zones = nearby
                self.publishedBounds = bounds
                if let current = self.lastValidLocation, self.isUsable(current) {
                    if self.publishedSources != sources || previous != geometry.context(at: snapshot.point(for: current)) {
                        // Driving depends on speed, not on the map.
                        if !self.highSpeed { self.transition.resetCandidate() }
                        self.lastProcessedFix = nil
                    }
                    self.apply(current)
                }
                self.publishedSources = sources
            } catch is CancellationError {
                // Newer geometry replaced this one.
            } catch {
                guard let self, generation == self.geometryGeneration else { return }
                self.searchError = error.localizedDescription
                Log.context.error("Zone geometry could not be generated")
            }
        }
    }

    private func scaledByDensity(_ records: [String: ContextClassifier.Zone], around location: CLLocation,
                                 projection: ZoneProjection) -> [String: ContextClassifier.Zone] {
        func project(_ coordinate: CLLocationCoordinate2D) -> ContextZoneGeometry.Point {
            projection.point(latitude: coordinate.latitude, longitude: coordinate.longitude)
        }
        let zones = Array(records.values)
        let points = zones.map { project($0.coordinate) }
        let searched = cache.map { project($0.location.coordinate) }
        var scaled = records
        for (index, zone) in zones.enumerated() {
            guard let profile = ContextClassifier.profile(for: zone.context) else { continue }
            let margin = searched.map { searchRadius - hypot($0.x - points[index].x, $0.y - points[index].y) }.max() ?? 0
            let radius = ZoneDensity.reach(of: profile.effectiveRadius,
                                           scale: ZoneDensity.scale(at: index, among: points, searchedMargin: margin))
            let distance = location.distance(from: CLLocation(latitude: zone.coordinate.latitude,
                                                              longitude: zone.coordinate.longitude))
            scaled[zone.id] = ContextClassifier.Zone(id: zone.id, name: zone.name, coordinate: zone.coordinate,
                                                     context: zone.context, radius: radius,
                                                     score: max(0, 1 - distance / radius) * profile.specificity)
        }
        return scaled
    }

    private func updateWeather(at location: CLLocation) {
        guard let weatherProvider else { return }
        if highSpeed && weatherRequestedAt == nil { return }
        let clock = now()
        if let weatherLocation, let weatherRequestedAt,
           clock.timeIntervalSince(weatherRequestedAt) < cacheLifetime,
           location.distance(from: weatherLocation) < 2_000 { return }
        weatherGeneration += 1
        let generation = weatherGeneration
        latestWeather = nil
        weatherRequestedAt = nil
        guard !highSpeed else {
            weatherProvider.cancel()
            return
        }
        weatherLocation = location
        weatherRequestedAt = clock
        weatherProvider.currentCondition(at: location) { [weak self] condition in
            guard let self, self.running, generation == self.weatherGeneration,
                  self.now().timeIntervalSince(clock) < self.cacheLifetime else { return }
            self.latestWeather = condition
            if condition == nil { self.weatherRequestedAt = nil }
            self.weatherStatus = condition == nil ? "Weather unavailable; using location." : nil
        }
    }

    private var dayPeriod: ContextClassifier.DayPeriod? {
        ContextClassifier.DayPeriod(hour: calendar.component(.hour, from: now()))
    }

    private func isInCustomPlace(_ location: CLLocation) -> Bool {
        zones.contains { zone in
            zone.isCustom && location.distance(from: CLLocation(latitude: zone.coordinate.latitude,
                                                                longitude: zone.coordinate.longitude)) < zone.radius
        }
    }

    private func apply(_ location: CLLocation) {
        guard lastProcessedFix.map({ location.timestamp > $0 }) ?? true else { return }
        let newSample = lastSpeedLocation?.timestamp != location.timestamp
        let speed: Double?
        if location.speed.isFinite, location.speed >= 0 {
            speed = location.speed
        } else if let previous = lastSpeedLocation, location.timestamp > previous.timestamp {
            let distance = max(0, location.distance(from: previous) - max(location.horizontalAccuracy, previous.horizontalAccuracy))
            speed = distance / location.timestamp.timeIntervalSince(previous.timestamp)
        } else {
            speed = nil
        }
        lastSpeedLocation = location
        if let speed { highSpeed = speed > (highSpeed ? ContextClassifier.drivingExitSpeed : ContextClassifier.drivingSpeedThreshold) }
        else if newSample { highSpeed = false }

        updateWeather(at: location)
        var baseScores: [MusicContext: Double] = [:]
        var geographic: MusicContext?
        if let snapshot, now().timeIntervalSince(snapshot.generatedAt) < cacheLifetime {
            let point = snapshot.point(for: location)
            if let scores = snapshot.geometry.scores(at: point) {
                baseScores = Dictionary(uniqueKeysWithValues: scores.compactMap { key, value in
                    MusicContext(storageKey: key).map { ($0, value) }
                })
                geographic = snapshot.geometry.context(at: point).flatMap(MusicContext.init(storageKey:))
                if customOnlyGeometry, geographic == .traveling {
                    geographic = nil
                    baseScores = [:]
                }
                boundaryDistance = geographic.map { snapshot.geometry.inwardDistance(at: point, context: $0.storageKey) }
            }
        }
        geographicContext = geographic
        guard geographic != nil || highSpeed else {
            transition.resetCandidate()
            boundaryDistance = nil
            weatherChangedWinner = false
            status = customOnlyGeometry ? "Nearby zones unavailable. Keeping the current music."
                : "Loading nearby zones. Keeping the current music."
            return
        }
        let uninterrupted = lastProcessedFix.map { location.timestamp.timeIntervalSince($0) <= 15 } ?? false
        lastProcessedFix = location.timestamp
        tickDebt(isMoving: uninterrupted && (speed ?? 0) >= 0.5)
        let weatherDisabled = ContextClassifier.weatherContext(for: latestWeather).map(disabledContexts.contains) ?? false
        let timedScores = ContextClassifier.applyTime(to: baseScores,
                                                      period: isInCustomPlace(location) ? nil : dayPeriod)
        let weatherScores = ContextClassifier.applyWeather(to: timedScores,
                                                           condition: highSpeed || weatherDisabled ? nil : latestWeather)
        let speedContext: MusicContext? = highSpeed ? (disabledContexts.contains(.driving) ? .traveling : .driving) : nil
        let debtFree: MusicContext = speedContext ?? ContextClassifier.winner(of: weatherScores) ?? .traveling
        weatherChangedWinner = speedContext == nil && debtFree != ContextClassifier.winner(of: timedScores) ?? .traveling
        contextScores = Dictionary(uniqueKeysWithValues: weatherScores.map { context, score in
            (context, score * ContextClassifier.debtMultiplier(for: varietyEnabled ? debt(for: context) : 0))
        })
        let observed: MusicContext = speedContext ?? ContextClassifier.winner(of: contextScores) ?? .traveling
        lastDebtFreeWinner = debtFree
        musicReason = highSpeed ? "High-speed travel" :
            (varietyEnabled && observed != debtFree ? "Variety" :
                (weatherChangedWinner ? "Weather adjustment" :
                    (debtFree != geographic ? "Time of day" :
                        (geographic == .traveling ? "No nearby place" : "Location"))))
        let modifier = highSpeed || observed != geographic
        let eligible = modifier || (boundaryDistance ?? 0) > max(25, location.horizontalAccuracy)
        process(observation: observed, observationIgnoringDebt: debtFree, evidenceAt: location.timestamp, eligible: eligible)
        if !eligible, observed != confirmedContext {
            status = "Near \(observed.displayName). Move farther inside to change music."
        }
    }

    func process(observation: MusicContext?, observationIgnoringDebt: MusicContext? = nil,
                 evidenceAt: Date? = nil, eligible: Bool = true) {
        let observed = observation ?? .traveling
        if let expiry = bufferExpiry, now() >= expiry {
            clearBuffer()
            persistState()
        }
        if observed == bufferedContext {
            transition.resetCandidate()
            status = "Keeping \(confirmedContext.displayName) briefly."
            return
        }
        if transition.observe(observed.storageKey, confirmed: confirmedContext.storageKey,
                              at: evidenceAt ?? now(), eligible: eligible) {
            confirm(observed, debtFreeWinner: observationIgnoringDebt ?? observation)
        } else if candidateContext != nil {
            status = transition.remainingResidence(at: now()) > 0
                ? "Entering \(observed.displayName). Keeping \(confirmedContext.displayName) briefly."
                : "Entering \(observed.displayName). Confirming location."
        } else if observed == confirmedContext {
            let area = observed == .driving ? observed : geographicContext ?? observed
            status = area == .driving || area == .traveling ? area.displayName : "In \(area.displayName)"
        }
    }

    private func confirm(_ context: MusicContext, debtFreeWinner: MusicContext?) {
        if varietyEnabled, debtFreeWinner == confirmedContext {
            bufferedContext = confirmedContext
            bufferExpiry = now().addingTimeInterval(switchBufferDuration)
        }
        confirmedContext = context
        transition.confirm(at: now())
        status = "Music: \(context.displayName)"
        persistState()
        Log.context.notice("Confirmed music context: \(context.storageKey, privacy: .public)")
        onContextChange?(context)
    }

    func tickDebt(isMoving: Bool) {
        let clock = now()
        defer { lastDebtTick = clock }
        guard varietyEnabled else {
            if !debts.isEmpty { debts = [:] }
            return
        }
        guard let previous = lastDebtTick else { return }
        let elapsed = clock.timeIntervalSince(previous)
        guard elapsed > 0 else { return }
        let delta = ContextClassifier.maxDebt * elapsed / debtAccumulationDuration
        var balances = debts
        for context in Set(balances.keys).union([confirmedContext]) {
            let balance = (balances[context] ?? 0) + (isMoving && context == confirmedContext ? delta : -delta)
            balances[context] = min(ContextClassifier.maxDebt, max(0, balance))
        }
        balances = balances.filter { $0.value > 0 }
        if debts != balances {
            debts = balances
            debtChanged = true
        }
        if let bufferedContext, debts[bufferedContext] == nil {
            clearBuffer()
            persistState()
        } else if debtChanged, lastSavedAt.map({ clock.timeIntervalSince($0) >= 60 }) ?? true {
            persistState()
        }
    }

    func debt(for context: MusicContext) -> Double { debts[context] ?? 0 }

    private func clearBuffer() {
        bufferedContext = nil
        bufferExpiry = nil
    }

    private struct PersistedState: Codable {
        let version: Int
        let confirmedContext: String
        let debts: [String: Double]
        let bufferedContext: String?
        let bufferExpiry: Date?
        let savedAt: Date
        let varietyEnabled: Bool?
        let lastConfirmedAt: Date?
    }

    private func saveVariety() {
        store.set(try? JSONEncoder().encode(varietyEnabled), forKey: Self.varietyDefaultsKey)
    }

    private func persistState() {
        let state = PersistedState(version: Self.persistedStateVersion, confirmedContext: confirmedContext.storageKey,
                                   debts: Dictionary(uniqueKeysWithValues: debts.map { ($0.key.storageKey, $0.value) }),
                                   bufferedContext: bufferedContext?.storageKey, bufferExpiry: bufferExpiry, savedAt: now(),
                                   varietyEnabled: nil, lastConfirmedAt: transition.lastConfirmedAt)
        do {
            store.set(try JSONEncoder().encode(state), forKey: Self.stateDefaultsKey)
            lastSavedAt = state.savedAt
            debtChanged = false
        } catch {
            Log.context.error("Context state could not be saved")
        }
    }

    private func restoreState() {
        guard let data = store.data(forKey: Self.stateDefaultsKey) else { return }
        do {
            let state = try JSONDecoder().decode(PersistedState.self, from: data)
            if state.version == 2, let enabled = state.varietyEnabled,
               store.data(forKey: Self.varietyDefaultsKey) == nil {
                varietyEnabled = enabled
                saveVariety()
            }
            let age = now().timeIntervalSince(state.savedAt)
            guard (1...Self.persistedStateVersion).contains(state.version), age >= 0, age <= maximumRestoreAge else {
                store.removeObject(forKey: Self.stateDefaultsKey)
                return
            }
            confirmedContext = MusicContext(storageKey: state.confirmedContext) ?? confirmedContext
            lastSavedAt = state.savedAt
            if let confirmedAt = state.lastConfirmedAt, confirmedAt <= now() { transition.confirm(at: confirmedAt) }
            if varietyEnabled {
                debts = Dictionary(uniqueKeysWithValues: state.debts.compactMap { key, value in
                    guard let context = MusicContext(storageKey: key), value.isFinite, value > 0 else { return nil }
                    return (context, min(value, ContextClassifier.maxDebt))
                })
                if let key = state.bufferedContext, let expiry = state.bufferExpiry, expiry > now() {
                    bufferedContext = MusicContext(storageKey: key)
                    bufferExpiry = expiry
                }
                lastDebtTick = state.savedAt
                tickDebt(isMoving: false)
            }
            status = "Restored music. Waiting for a reliable location."
        } catch {
            store.removeObject(forKey: Self.stateDefaultsKey)
            Log.context.notice("Discarded incompatible context state")
        }
    }
}
