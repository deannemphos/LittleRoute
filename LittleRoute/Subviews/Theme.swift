//
//  Theme.swift
//  LittleRoute
//
//  App-wide theme selection. Persisted via @AppStorage(AppTheme.storageKey).
//  Tokens switch between Rally, Y2K and a flat, monochrome Minimal look.
//

import SwiftUI

extension EnvironmentValues {
    @Entry var effectsEnabled = true
}

struct PressFeedback: ViewModifier {
    let pressed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppTheme.storageKey) private var themeRaw = AppTheme.defaultTheme.rawValue

    func body(content: Content) -> some View {
        if AppTheme.current(from: themeRaw) == .rally {
            content.modifier(RallySquash(pressed: pressed))
        } else {
            content
                .opacity(pressed ? 0.75 : 1)
                .scaleEffect(pressed && !reduceMotion ? 0.95 : 1)
                .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: pressed)
        }
    }
}

struct PlayerButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .modifier(PressFeedback(pressed: configuration.isPressed))
    }
}

enum AppTheme: String, CaseIterable {
    case rally = "Rally"
    case y2k = "Y2K"
    case minimal = "Minimal"
    // SapphireTheme.swift's styles key off this case, but the theme isn't wired
    // into the tokens or ContentView yet, so it stays out of the toggle below.
    case sapphire = "Sapphire"

    static let storageKey = "appTheme"
    static let defaultTheme = AppTheme.rally

    static let selectable: [AppTheme] = [.rally, .minimal, .y2k]

    // MARK: - Tokens
    var background: AnyShapeStyle {
        switch self {
        case .rally: AnyShapeStyle(Rally.paper)
        case .y2k: AnyShapeStyle(Y2K.backgroundGradient)
        case .minimal, .sapphire: AnyShapeStyle(Color(.systemBackground))
        }
    }

    var titleStyle: AnyShapeStyle {
        switch self {
        case .rally: AnyShapeStyle(Rally.rosso)
        case .y2k: AnyShapeStyle(Y2K.chromeGradient)
        case .minimal, .sapphire: AnyShapeStyle(Color.primary)
        }
    }

    var titleGlow: Color { self == .y2k ? Y2K.purple.opacity(0.5) : .clear }

    var primaryText: Color {
        switch self {
        case .rally: Rally.ink
        case .y2k: .white
        case .minimal, .sapphire: .primary
        }
    }

    var secondaryText: Color {
        switch self {
        case .rally: Rally.inkSoft
        case .y2k: .white.opacity(0.8)
        case .minimal, .sapphire: .secondary
        }
    }

    var accent: Color {
        switch self {
        case .rally: Rally.rosso
        case .y2k: Y2K.pink
        case .minimal, .sapphire: .primary
        }
    }

    var controlTint: Color {
        switch self {
        case .rally: Rally.accentText
        case .y2k: Y2K.purple
        case .minimal, .sapphire: .primary
        }
    }

    var rim: AnyShapeStyle {
        switch self {
        case .rally: AnyShapeStyle(Rally.ink)
        case .y2k: AnyShapeStyle(Y2K.chromeGradient)
        case .minimal, .sapphire: AnyShapeStyle(Color(.separator))
        }
    }

    var rimWidth: CGFloat {
        switch self {
        case .rally: 2.5
        case .y2k: 2.0
        case .minimal, .sapphire: 1.0
        }
    }

    var shadowColor: Color { self == .y2k ? .black.opacity(0.35) : .clear }

    var surface: Color {
        switch self {
        case .rally: Rally.card
        case .y2k: .white.opacity(0.55)
        case .minimal, .sapphire: Color(.secondarySystemBackground)
        }
    }

    var labelPaper: Color {
        switch self {
        case .rally: Rally.cream
        case .y2k: Y2K.chromeLight
        case .minimal, .sapphire: Color(.secondarySystemBackground)
        }
    }

    var labelInk: Color {
        switch self {
        case .rally: Rally.printInk
        case .y2k: Y2K.chromeDark
        case .minimal, .sapphire: .primary
        }
    }
}

extension AppTheme {
    static func current(from rawValue: String) -> AppTheme {
        AppTheme(rawValue: rawValue) ?? defaultTheme
    }
}

// MARK: - Dynamic Type plumbing

// System font at `size`, scaled along `textStyle`'s Dynamic Type curve.
//
// SwiftUI's `Font.system(size:)` is frozen at whatever number you hand it, and
// `relativeTo:` only exists on `Font.custom` — which needs a real font name, so
// it's no help for the system face. `@ScaledMetric` is the piece that actually
// reads the user's text-size setting out of the environment, and it has to live
// on a view, which is why this is a modifier and not a `Font` extension.
struct ScaledSystemFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let weight: Font.Weight
    private let design: Font.Design
    private let width: Font.Width
    private let italic: Bool

    init(size: CGFloat, relativeTo textStyle: Font.TextStyle, weight: Font.Weight, design: Font.Design,
         width: Font.Width = .standard, italic: Bool = false) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: textStyle)
        self.weight = weight
        self.design = design
        self.width = width
        self.italic = italic
    }

    func body(content: Content) -> some View {
        let font = Font.system(size: size, weight: weight, design: design).width(width)
        content.font(italic ? font.italic() : font)
    }
}

extension View {
    func scaledFont(
        size: CGFloat,
        relativeTo textStyle: Font.TextStyle,
        weight: Font.Weight = .regular,
        design: Font.Design = .default,
        width: Font.Width = .standard,
        italic: Bool = false
    ) -> some View {
        modifier(ScaledSystemFont(size: size, relativeTo: textStyle, weight: weight, design: design,
                                  width: width, italic: italic))
    }
}

// MARK: - Type scale
//
// Every font in the app used to be a fixed `.system(size:)`, so the text-size
// setting did nothing at all. Rather than fix that up one call site at a time,
// the sizes live here as named roles — because the *weight and design* half of
// each font was already a theme decision (Y2K is rounded and heavy, Minimal is
// plain) and that same ternary was being copy-pasted into every view. One token,
// one place to retune, and the two themes can't drift apart by accident.
extension AppTheme {
    enum TypeRole {
        case wordmark           // "LittleRoute"
        case contextLabel       // current context, under the wordmark
        case sectionHeader      // "UP NEXT"
        case rowTitle           // queue row, song title
        case rowSubtitle        // queue row, artist
        case cardTitle          // library card, song title
        case cardSubtitle       // library card, artist
        case chipLabel          // library context tag
        case pillLabel          // shuffle / update-context buttons
        case controlGlyph       // top-bar SF Symbols
        case disclosureGlyph    // library card chevron
        case drawerGlyph        // queue grab-tab chevron
        case emptyStateGlyph    // library empty-state icon
        case songTitle
        case songArtist
        case plate
        case displayHeadline
    }

    // Base point size plus the system text style whose curve it rides. The style
    // is picked for its *rate of growth*, not to match the size: big display type
    // rides the shallow largeTitle curve so the wordmark doesn't eat the screen,
    // while small print rides caption, which grows hardest where it's needed most.
    private func typeSize(_ role: TypeRole) -> (size: CGFloat, style: Font.TextStyle) {
        switch role {
        case .wordmark:        return (38.0, .largeTitle)
        case .contextLabel:    return (15.0, .subheadline)
        case .sectionHeader:   return (20.0, .title3)
        case .rowTitle:        return (15.0, .subheadline)
        case .rowSubtitle:     return (12.0, .caption)
        case .cardTitle:       return (16.0, .callout)
        case .cardSubtitle:    return (13.0, .footnote)
        case .chipLabel:       return (12.0, .caption)
        case .pillLabel:       return (14.0, .footnote)
        case .controlGlyph:    return (16.0, .body)
        case .disclosureGlyph: return (13.0, .footnote)
        case .drawerGlyph:     return (18.0, .body)
        case .emptyStateGlyph: return (44.0, .largeTitle)
        case .songTitle:       return (22.0, .title2)
        case .songArtist:      return (15.0, .subheadline)
        case .plate:           return (13.0, .caption)
        case .displayHeadline: return (30.0, .largeTitle)
        }
    }

    private func typeWeight(_ role: TypeRole) -> Font.Weight {
        switch self {
        case .rally:
            switch role {
            case .wordmark, .sectionHeader, .songTitle, .plate, .displayHeadline: return .black
            case .pillLabel, .chipLabel: return .heavy
            case .contextLabel, .rowTitle, .cardTitle, .drawerGlyph, .disclosureGlyph, .controlGlyph: return .bold
            case .rowSubtitle, .songArtist: return .medium
            case .cardSubtitle, .emptyStateGlyph: return .regular
            }
        case .y2k, .minimal, .sapphire:
            let isY2K = self == .y2k
            switch role {
            case .wordmark:        return isY2K ? .black : .semibold
            case .contextLabel:    return isY2K ? .bold : .regular
            case .sectionHeader:   return isY2K ? .black : .semibold
            case .rowTitle:        return isY2K ? .bold : .medium
            case .pillLabel:       return isY2K ? .heavy : .medium
            case .songTitle:       return isY2K ? .black : .bold
            case .displayHeadline: return isY2K ? .black : .bold
            case .plate:           return .bold
            case .songArtist:      return .regular
            case .rowSubtitle:     return .medium
            case .cardTitle:       return .semibold
            case .cardSubtitle:    return .regular
            case .chipLabel:       return .semibold
            case .disclosureGlyph: return .semibold
            case .drawerGlyph:     return .bold
            case .controlGlyph:    return .regular
            case .emptyStateGlyph: return .regular
            }
        }
    }

    private func isDecal(_ role: TypeRole) -> Bool {
        guard self == .rally else { return false }
        switch role {
        case .wordmark, .sectionHeader, .pillLabel, .chipLabel, .songTitle, .plate, .displayHeadline: return true
        default: return false
        }
    }

    private func typeWidth(_ role: TypeRole) -> Font.Width {
        guard isDecal(role) else { return .standard }
        return role == .wordmark ? .compressed : .condensed
    }

    // Y2K is the rounded one. Glyph roles stay on the default face regardless:
    // SF Symbols have no rounded cut, so asking for one just does nothing.
    private func typeDesign(_ role: TypeRole) -> Font.Design {
        switch role {
        case .controlGlyph, .disclosureGlyph, .drawerGlyph, .emptyStateGlyph:
            return .default
        default:
            return self == .y2k ? .rounded : .default
        }
    }

    func typeMetrics(_ role: TypeRole) -> (size: CGFloat, style: Font.TextStyle, weight: Font.Weight,
                                           design: Font.Design, width: Font.Width, italic: Bool) {
        let base = typeSize(role)
        return (base.size, base.style, typeWeight(role), typeDesign(role), typeWidth(role), isDecal(role))
    }
}

extension View {
    // Apply a theme type role. Scales with the user's text-size setting.
    func themedFont(_ role: AppTheme.TypeRole, theme: AppTheme) -> some View {
        let metrics = theme.typeMetrics(role)
        return scaledFont(
            size: metrics.size,
            relativeTo: metrics.style,
            weight: metrics.weight,
            design: metrics.design,
            width: metrics.width,
            italic: metrics.italic
        )
    }
}

// Round playback button — glossy in Y2K, flat circle in Minimal
struct ThemedRoundButtonStyle: ButtonStyle {
    var theme: AppTheme
    var size: CGFloat = 64.0
    var tint: Color = Y2K.cyan

    func makeBody(configuration: Configuration) -> some View {
        if theme == .rally {
            RallyDiscButtonStyle(size: size).makeBody(configuration: configuration)
        } else if theme == .y2k {
            Y2KGlossyButtonStyle(size: size, tint: tint).makeBody(configuration: configuration)
        } else {
            configuration.label
                // deliberately NOT Dynamic Type: this glyph is sized to the button
                // it sits in, and the button is a fixed 60/80pt hit target. Letting
                // the arrow grow past its own circle would look broken without
                // making anything easier to hit — the target is already well over
                // the 44pt minimum at every text size.
                .font(.system(size: size * 0.34, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: size, height: size)
                .background(Circle().fill(Color(.secondarySystemBackground)))
                .modifier(PressFeedback(pressed: configuration.isPressed))
        }
    }
}

// Pill button — chrome in Y2K, thin outline in Minimal
struct ThemedPillButtonStyle: ButtonStyle {
    var theme: AppTheme
    var tint: Color = Y2K.pink
    var isActive: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        if theme == .rally {
            RallyPillButtonStyle(isActive: isActive).makeBody(configuration: configuration)
        } else if theme == .y2k {
            Y2KPillButtonStyle(tint: tint, isActive: isActive).makeBody(configuration: configuration)
        } else {
            configuration.label
                .themedFont(.pillLabel, theme: theme)
                .foregroundStyle(isActive ? AnyShapeStyle(Color(.systemBackground)) : AnyShapeStyle(.primary))
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(
                    Capsule().fill(isActive ? AnyShapeStyle(Color.primary) : AnyShapeStyle(.clear))
                )
                .overlay(Capsule().strokeBorder(Color(.separator), lineWidth: 1))
                .modifier(PressFeedback(pressed: configuration.isPressed))
        }
    }
}
