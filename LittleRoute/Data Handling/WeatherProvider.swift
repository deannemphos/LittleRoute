import Foundation
import CoreLocation
import WeatherKit
import os

@MainActor
protocol WeatherProviding {
    func currentCondition(at location: CLLocation,
                          completion: @escaping (ContextClassifier.Condition?) -> Void)
    func cancel()
}

extension WeatherProviding {
    func cancel() {}
}

@MainActor
final class WeatherKitProvider: WeatherProviding {
    private let service = WeatherService.shared
    private var request: Task<Void, Never>?
    private var nextAttempt = Date.distantPast
    private var failures = 0

    func currentCondition(at location: CLLocation,
                          completion: @escaping (ContextClassifier.Condition?) -> Void) {
        guard Date() >= nextAttempt else {
            completion(nil)
            return
        }
        cancel()
        request = Task { @MainActor in
            do {
                let current = try await self.service.weather(for: location, including: .current)
                guard !Task.isCancelled else { return }
                self.failures = 0
                completion(Self.bucket(current.condition))
            } catch {
                guard !Task.isCancelled else { return }
                self.failures += 1
                self.nextAttempt = Date().addingTimeInterval(min(600, 30 * pow(2, Double(min(self.failures - 1, 5)))))
                Log.weather.error("Weather unavailable; backing off before retry. Check connectivity and WeatherKit provisioning.")
                completion(nil)
            }
        }

    }

    func cancel() {
        request?.cancel()
        request = nil
    }

    static func attribution() async -> WeatherAttribution? {
        do {
            return try await WeatherService.shared.attribution
        } catch {
            Log.weather.error("Weather attribution unavailable")
            return nil
        }
    }

    nonisolated static func bucket(_ condition: WeatherCondition) -> ContextClassifier.Condition {
        switch condition {
        case .drizzle, .rain, .heavyRain, .sunShowers,
             .isolatedThunderstorms, .scatteredThunderstorms, .thunderstorms,
             .strongStorms, .hurricane, .tropicalStorm, .hail,
             .freezingDrizzle, .freezingRain:
            return .rainy
        case .flurries, .snow, .heavySnow, .sunFlurries, .blowingSnow,
             .blizzard, .sleet, .wintryMix:
            return .snowy
        default:
            return .clear
        }
    }
}
