import SwiftUI

// Every context a song can be tagged with.
// Raw values are saved to disk, so never change them. Change displayName instead.
enum MusicContext: String, CaseIterable, Sendable {
    case all = "all"
    case gym = "gym"
    case restaurant = "restaurant"
    case store = "store"
    case park = "park"
    case home = "home"
    case work = "work"
    case street = "street"
    case driving = "driving"
    case beach = "beach"
    case mountain = "mountain"
    case city = "city"
    case town = "town"
    case water = "water"
    case rainy = "rainy" // weather
    case snowy = "snowy" // weather
    case traveling = "traveling" // no known place nearby, or moving faster than 35 mph
    case nightlife = "nightlife"
}

// MARK: Storage
extension MusicContext {

    // The value saved to disk.
    var storageKey: String { rawValue }

    // nil for an unknown key. Callers should keep unknown tags rather than delete them.
    init?(storageKey: String) {
        self.init(rawValue: storageKey)
    }
}

// MARK: Presentation
extension MusicContext {

    // The name shown to the user. Safe to change.
    var displayName: String {
        switch self {
        case .all: return "All"
        case .gym: return "Gyms"
        case .restaurant: return "Restaurants"
        case .store: return "Stores"
        case .park: return "Parks"
        case .home: return "Home"
        case .work: return "Work"
        case .street: return "Streets"
        case .driving: return "Driving"
        case .beach: return "Beaches"
        case .mountain: return "Mountains"
        case .city: return "Cities"
        case .town: return "Towns"
        case .water: return "Water"
        case .rainy: return "Rainy"
        case .snowy: return "Snowy"
        case .traveling: return "Traveling"
        case .nightlife: return "Nightlife"
        }
    }
}
