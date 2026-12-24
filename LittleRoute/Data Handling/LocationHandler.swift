import Foundation
import CoreLocation
import MapKit
import Observation
import os

@MainActor
@Observable
final class LocationHandler: NSObject, @preconcurrency CLLocationManagerDelegate, POIProviding {
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var search: MKLocalSearch?
    @ObservationIgnored private var searchGeneration = 0
    @ObservationIgnored private var updating = false
    @ObservationIgnored private var sampleInterval: TimeInterval = 5
    private(set) var authorizationStatus: CLAuthorizationStatus?
    private(set) var currentLocation: CLLocation?
    private(set) var locationMessage: String?
    private(set) var hasReducedAccuracy = false
    @ObservationIgnored var onLocationUpdate: ((CLLocation) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.showsBackgroundLocationIndicator = true
        locationManagerDidChangeAuthorization(manager)
    }

    var isAuthorized: Bool { authorizationStatus == .authorizedWhenInUse || authorizationStatus == .authorizedAlways }

    func requestLocationAuthorization() {
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
    }

    func requestBackgroundAuthorization() {
        guard manager.authorizationStatus == .authorizedWhenInUse else { return }
        manager.requestAlwaysAuthorization()
    }

    func configure(_ mode: AdaptationPolicy.Mode, settled: Bool, lowEnergy: Bool) {
        if mode == .off {
            guard updating else { return }
            updating = false
            manager.stopUpdatingLocation()
            manager.allowsBackgroundLocationUpdates = false
            currentLocation = nil
            return
        }
        // Confirming a context needs regular updates, even when the user is still.
        sampleInterval = lowEnergy ? 8 : 5
        let filter: CLLocationDistance = settled ? (lowEnergy ? 25 : 15) : kCLDistanceFilterNone
        if manager.distanceFilter != filter { manager.distanceFilter = filter }
        let background = mode == .backgroundCapable
        if manager.allowsBackgroundLocationUpdates != background {
            manager.allowsBackgroundLocationUpdates = background
        }
        // Without Always, updates that pause in the background never resume.
        manager.pausesLocationUpdatesAutomatically = manager.authorizationStatus == .authorizedAlways
        guard !updating else { return }
        updating = true
        manager.startUpdatingLocation()
    }

    func cancelSearch() {
        searchGeneration += 1
        search?.cancel()
        search = nil
    }

    func getPointsOfInterest(radius: CLLocationDistance, filter: [MKPointOfInterestCategory]? = nil,
                             completion: @escaping @MainActor (Result<[MKMapItem], Error>) -> Void) {
        guard updating, let location = currentLocation else {
            completion(.failure(CLError(.locationUnknown)))
            return
        }
        cancelSearch()
        let generation = searchGeneration
        let request = MKLocalPointsOfInterestRequest(center: location.coordinate, radius: radius)
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: filter ?? Array(ContextClassifier.categoryMap.keys))
        let pending = MKLocalSearch(request: request)
        search = pending
        pending.start { [weak self] response, error in
            Task { @MainActor in
                guard let self, generation == self.searchGeneration else { return }
                self.search = nil
                if let failure = error as? MKError, failure.code == .placemarkNotFound {
                    // MapKit also reports an empty POI search as "no results".
                    completion(.success([]))
                } else if let error {
                    completion(.failure(error))
                } else if let response {
                    completion(.success(response.mapItems))
                } else {
                    completion(.failure(CLError(.locationUnknown)))
                }
            }
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorizationStatus = manager.authorizationStatus
        hasReducedAccuracy = manager.accuracyAuthorization == .reducedAccuracy
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            locationMessage = hasReducedAccuracy ? "Precise location is off. Automatic changes may be unavailable." : nil
        case .denied, .restricted:
            currentLocation = nil
            locationMessage = "Location is unavailable. You can still play your music manually."
        case .notDetermined:
            locationMessage = "Enable location to adapt music to your surroundings."
        @unknown default:
            locationMessage = "Location authorization is unavailable."
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard updating, let location = locations.last, CLLocationCoordinate2DIsValid(location.coordinate),
              location.horizontalAccuracy >= 0, location.horizontalAccuracy.isFinite else { return }
        let age = Date().timeIntervalSince(location.timestamp)
        guard age >= -1, age <= 15 else { return }
        if let previous = currentLocation {
            guard location.timestamp > previous.timestamp else { return }
            if location.timestamp.timeIntervalSince(previous.timestamp) < sampleInterval,
               previous.horizontalAccuracy <= 50 || location.horizontalAccuracy > 50,
               manager.distanceFilter == kCLDistanceFilterNone { return }
        }
        currentLocation = location
        locationMessage = location.horizontalAccuracy > 50
            ? "Location is uncertain. Keeping the current music." : nil
        onLocationUpdate?(location)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard updating else { return }
        if let failure = error as? CLError, failure.code == .locationUnknown {
            locationMessage = "Waiting for a reliable location."
            Log.location.debug("Waiting for a location fix")
        } else {
            locationMessage = "Location is unavailable. Keeping the current music."
            Log.location.error("Location update failed")
        }
    }
}
