import SwiftUI

/// One hue in five steps, plus ink and a single accent. Values come from the design tokens.
struct Palette: Equatable, Sendable {
    let ground: Color
    let tone: Color
    let art: Color
    let shade: Color
    let ink: Color
    let sub: Color
    let accent: Color
    let isDark: Bool

    private init(ground: UInt32, tone: UInt32, art: UInt32, shade: UInt32, sub: UInt32, accent: UInt32,
                 dark: Bool = false) {
        self.ground = Color(hex: ground)
        self.tone = Color(hex: tone)
        self.art = Color(hex: art)
        self.shade = Color(hex: shade)
        self.sub = Color(hex: sub)
        self.accent = Color(hex: accent)
        ink = dark ? .white : .routeBlack
        isDark = dark
    }

    var colorScheme: ColorScheme { isDark ? .dark : .light }

    /// The step that shows this palette's place on `surroundings`. Dark grounds sink into night paper.
    func fill(on surroundings: Palette) -> KeyPath<Palette, Color> {
        isDark && surroundings == .paperNight ? \.art : \.ground
    }

    /// The paper screens follow the system's appearance; everything else follows the place.
    @MainActor static var paper: Palette { SystemAppearance.shared.isDark ? .paperNight : .paperDay }
    static let paperDay = Palette(ground: 0xF6F6F3, tone: 0xE3E3E0, art: 0xFFFFFF, shade: 0xC7C7C5, sub: 0x515151, accent: 0xFF4FBF)
    static let paperNight = Palette(ground: 0x17171A, tone: 0x2A2A2E, art: 0x232327, shade: 0x45454A, sub: 0xC9C9C6, accent: 0xFF4FBF, dark: true)
    static let all = Palette(ground: 0xD9D8D2, tone: 0xC8C8C2, art: 0xFBFAF6, shade: 0xB9B7AE, sub: 0x525251, accent: 0xFF4FBF)
    static let gym = Palette(ground: 0xFF8A3D, tone: 0xEB8039, art: 0xFFD2A8, shade: 0xF06A1E, sub: 0x4A2B18, accent: 0xFFF04D)
    static let restaurant = Palette(ground: 0xFF8377, tone: 0xEB796E, art: 0xFFD8CC, shade: 0xF0594E, sub: 0x472826, accent: 0xFFE14D)
    static let store = Palette(ground: 0xAFA1FF, tone: 0xA295EB, art: 0xE3DCFF, shade: 0x8E7DF0, sub: 0x37334D, accent: 0xFFE100)
    static let park = Palette(ground: 0x74C85C, tone: 0x6CB956, art: 0xD3F2B8, shade: 0x4FA83C, sub: 0x294122, accent: 0xFF9CCB)
    static let home = Palette(ground: 0xA8DEDC, tone: 0x9BCDCB, art: 0xFBF1EA, shade: 0x74BDBB, sub: 0x405252, accent: 0xFF8B6B)
    static let work = Palette(ground: 0xF6AFC0, tone: 0xE3A2B2, art: 0xFFF3F1, shade: 0xE8849D, sub: 0x533D43, accent: 0x5BD45A)
    static let street = Palette(ground: 0x3D3D40, tone: 0x505053, art: 0x525EA8, shade: 0x54545A, sub: 0xE4E4E4, accent: 0xFFF04D, dark: true)
    static let driving = Palette(ground: 0xF3BD2E, tone: 0xE0AF2B, art: 0xFFE9A6, shade: 0xD79A12, sub: 0x554316, accent: 0x6FA8FF)
    static let beach = Palette(ground: 0x8AA6FF, tone: 0x809AEB, art: 0xDCE5FF, shade: 0x6C89F2, sub: 0x2B334A, accent: 0xFFF04D)
    static let mountain = Palette(ground: 0xC9B7A3, tone: 0xBAA997, art: 0xFBF6EE, shade: 0xA48F78, sub: 0x433E39, accent: 0xFF7A45)
    static let city = Palette(ground: 0x2230A8, tone: 0x3845B1, art: 0x4557D2, shade: 0x3446CC, sub: 0xE0E2F3, accent: 0xFFD84D, dark: true)
    static let town = Palette(ground: 0xF2CFA0, tone: 0xDFBF94, art: 0xFFF4DF, shade: 0xDDA768, sub: 0x594D3E, accent: 0xF2604A)
    static let water = Palette(ground: 0x0C4A80, tone: 0x245C8D, art: 0x256CA6, shade: 0x1B629F, sub: 0xE4EBF1, accent: 0xFFF04D, dark: true)
    static let rainy = Palette(ground: 0x35424F, tone: 0x495561, art: 0x4F6B82, shade: 0x435767, sub: 0xE9EAEC, accent: 0xFFD84D, dark: true)
    static let snowy = Palette(ground: 0xCFE3F2, tone: 0xBFD2E0, art: 0xFFFFFF, shade: 0x8FB6D3, sub: 0x51585E, accent: 0xFF6B5E)
    static let traveling = Palette(ground: 0xC4EE3C, tone: 0xB5DC38, art: 0xF1FFBE, shade: 0x98C41A, sub: 0x4D5C1D, accent: 0xFF7AC6)
    static let nightlife = Palette(ground: 0x210F24, tone: 0x37273A, art: 0xB01E7E, shade: 0x5C1A4E, sub: 0xE0DDE0, accent: 0xC2FF3D, dark: true)
}

extension Color {
    static let routeBlack = Color(hex: 0x0A0A0B)
    static let remove = Color(hex: 0xD3001B)

    fileprivate init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

extension EnvironmentValues {
    @Entry var palette = Palette.paperDay
}

extension MusicContext {
    var palette: Palette {
        switch self {
        case .all: .all
        case .gym: .gym
        case .restaurant: .restaurant
        case .store: .store
        case .park: .park
        case .home: .home
        case .work: .work
        case .street: .street
        case .driving: .driving
        case .beach: .beach
        case .mountain: .mountain
        case .city: .city
        case .town: .town
        case .water: .water
        case .rainy: .rainy
        case .snowy: .snowy
        case .traveling: .traveling
        case .nightlife: .nightlife
        }
    }
}
