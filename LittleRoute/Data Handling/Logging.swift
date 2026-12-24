import Foundation
import os

// MARK: - Loggers

// One logger per category, for filtering in Console.app.
// Song names and errors are logged as .public. Never log coordinates or place names.
enum Log {
    private static let subsystem = "nemphos.LittleRoute"

    // Audio session, interruptions, route changes and transport.
    static let playback = Logger(subsystem: subsystem, category: "playback")

    // Song imports and library storage.
    static let library = Logger(subsystem: subsystem, category: "library")

    // Location authorization and delivery failures.
    static let location = Logger(subsystem: subsystem, category: "location")

    // Context changes and place searches.
    static let context = Logger(subsystem: subsystem, category: "context")

    // WeatherKit.
    static let weather = Logger(subsystem: subsystem, category: "weather")

    // Tips.
    static let walkthrough = Logger(subsystem: subsystem, category: "walkthrough")

    // Schema migrations.
    static let migration = Logger(subsystem: subsystem, category: "migration")

    // MARK: - Signposts

    // Timed intervals for Instruments.
    static let poiSearch = OSSignposter(subsystem: subsystem, category: "poi-search")
    static let zoneGeometry = OSSignposter(subsystem: subsystem, category: "zone-geometry")
}
