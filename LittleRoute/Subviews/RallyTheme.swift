//
//  RallyTheme.swift
//  LittleRoute
//
//  Rally: helmet red, newsprint cream, rally-car marigold, desert sky.
//  Palette and print effects are drawn from docs/reference/.
//

import SwiftUI
import UIKit

enum Rally {
    static let paper = adaptive(light: 0xF3EAD3, dark: 0x1A0D0B)
    static let ink = adaptive(light: 0x1B1512, dark: 0xF3EAD3)
    static let inkSoft = adaptive(light: 0x4F443B, dark: 0xC9BBA0)
    static let card = adaptive(light: 0xFBF5E6, dark: 0x2A1814)
    static let rosso = adaptive(light: 0xC8201A, dark: 0xE0352B)
    static let oxblood = adaptive(light: 0x5E0F0B, dark: 0x3A0906)
    static let marigold = fixed(0xF2B01E)
    static let dune = adaptive(light: 0xE7B95A, dark: 0x3B2A14)
    static let sky = fixed(0x8E9BD0)
    static let navy = adaptive(light: 0x2A2E6E, dark: 0xC9CFF0)
    static let bubblegum = fixed(0xF1A3BE)
    static let kelly = adaptive(light: 0x3FA23A, dark: 0x55B84F)
    static let cuff = fixed(0x5DB6E6)

    static let cream = fixed(0xF3EAD3)
    static let printInk = fixed(0x1B1512)
    static let decalNavy = fixed(0x2A2E6E)
    static let vinyl = fixed(0x161112)
    static let accentText = adaptive(light: 0xC8201A, dark: 0xF2B01E)

    static var liveryStripe: LinearGradient { livery(startPoint: .leading, endPoint: .trailing) }

    static func livery(startPoint: UnitPoint, endPoint: UnitPoint) -> LinearGradient {
        let colors = [rosso, ink, marigold, sky]
        let stops = colors.enumerated().flatMap { index, color in
            [Gradient.Stop(color: color, location: CGFloat(index) / 4),
             Gradient.Stop(color: color, location: CGFloat(index + 1) / 4)]
        }
        return LinearGradient(stops: stops, startPoint: startPoint, endPoint: endPoint)
    }

    static let grain: UIImage = {
        let side = 128
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        var generator = SeededGenerator(seed: 0x4C52_5241_4C4C_59)
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            for _ in 0..<1_400 {
                let speck = CGRect(x: Int.random(in: 0..<side, using: &generator),
                                   y: Int.random(in: 0..<side, using: &generator),
                                   width: 1, height: 1)
                let isDark = Bool.random(using: &generator)
                UIColor(white: isDark ? 0 : 1, alpha: .random(in: 0.25...0.9, using: &generator)).setFill()
                context.fill(speck)
            }
        }
    }()

    private static func fixed(_ hex: UInt32) -> Color { Color(uiColor: uiColor(hex)) }

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? uiColor(dark) : uiColor(light) })
    }

    private static func uiColor(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1)
    }
}

private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

// MARK: - Context tints

extension MusicContext {
    func tint(for theme: AppTheme) -> Color {
        theme == .rally ? rallyTint : tintColor
    }

    var rallyTint: Color {
        switch self {
        case .beach: Rally.cuff
        case .park: Color(red: 0x3F / 255, green: 0xA2 / 255, blue: 0x3A / 255)
        case .gym: Rally.marigold
        case .restaurant: Color(red: 0xC8 / 255, green: 0x20 / 255, blue: 0x1A / 255)
        case .store: Rally.bubblegum
        case .city: Rally.sky
        case .rainy: Rally.decalNavy
        case .snowy: Color(red: 0xC9 / 255, green: 0xCF / 255, blue: 0xF0 / 255)
        case .home: Color(red: 0xE7 / 255, green: 0xB9 / 255, blue: 0x5A / 255)
        case .work: Color(red: 0x5E / 255, green: 0x0F / 255, blue: 0x0B / 255)
        default: Rally.printInk
        }
    }

    var rallyTintText: Color {
        switch self {
        case .restaurant, .rainy, .work: Rally.cream
        case .beach, .park, .gym, .store, .city, .snowy, .home: Rally.printInk
        default: Rally.cream
        }
    }
}

// MARK: - Print effects

struct RallyPaper: View {
    var body: some View {
        Rally.paper
            .overlay {
                Image(uiImage: Rally.grain)
                    .resizable(resizingMode: .tile)
                    .opacity(0.09)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct RallyMisprint<S: InsettableShape>: ViewModifier {
    let shape: S
    var fill: AnyShapeStyle
    var outline: CGFloat = 2.5
    var registration: CGFloat = 1

    func body(content: Content) -> some View {
        content
            .background(shape.fill(fill))
            .overlay(shape.strokeBorder(Rally.ink, lineWidth: outline))
            .background {
                ZStack {
                    shape.fill(Rally.marigold).offset(x: 2 * registration, y: 3 * registration)
                    shape.fill(Rally.cuff).offset(x: -1.5 * registration, y: 1.5 * registration)
                }
            }
    }
}

extension View {
    func rallyMisprint<S: InsettableShape>(_ shape: S, fill: some ShapeStyle = Rally.card,
                                           outline: CGFloat = 2.5, registration: CGFloat = 1) -> some View {
        modifier(RallyMisprint(shape: shape, fill: AnyShapeStyle(fill), outline: outline, registration: registration))
    }

    func rallyMisprintText() -> some View {
        shadow(color: Rally.cuff, radius: 0, x: -1.5, y: 1.5)
            .shadow(color: Rally.marigold, radius: 0, x: 2, y: 2)
    }
}

struct RallyStar: InsettableShape {
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let frame = rect.insetBy(dx: inset, dy: inset)
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let outer = min(frame.width, frame.height) / 2
        let inner = outer * 0.42
        var path = Path()
        for point in 0..<10 {
            let radius = point.isMultiple(of: 2) ? outer : inner
            let angle = Double(point) * .pi / 5 - .pi / 2
            let vertex = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
            point == 0 ? path.move(to: vertex) : path.addLine(to: vertex)
        }
        path.closeSubpath()
        return path
    }

    func inset(by amount: CGFloat) -> RallyStar { RallyStar(inset: inset + amount) }
}

struct RallyPlate<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .foregroundStyle(Rally.printInk)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 5).fill(Rally.cream))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Rally.printInk, lineWidth: 2))
    }
}

struct RallyDecalHeader: View {
    let title: String
    let theme: AppTheme

    init(_ title: String, theme: AppTheme) {
        self.title = title
        self.theme = theme
    }

    var body: some View {
        if theme == .rally {
            Label {
                Text(title.uppercased()).themedFont(.pillLabel, theme: theme)
            } icon: {
                RallyStar().fill(Rally.accentText).frame(width: 10, height: 10)
            }
            .foregroundStyle(Rally.accentText)
            .accessibilityLabel(title)
        } else {
            Text(title)
        }
    }
}

// MARK: - Controls

struct RallySquash: ViewModifier {
    let pressed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(x: pressed && !reduceMotion ? 1.06 : 1,
                         y: pressed && !reduceMotion ? 0.9 : 1,
                         anchor: .bottom)
            .offset(y: pressed && !reduceMotion ? 2 : 0)
            .opacity(pressed && reduceMotion ? 0.75 : 1)
            .animation(reduceMotion ? nil
                       : pressed ? .snappy(duration: 0.08) : .spring(response: 0.3, dampingFraction: 0.42),
                       value: pressed)
    }
}

struct RallyDiscButtonStyle: ButtonStyle {
    var size: CGFloat = 64
    var fill: Color = Rally.rosso
    var glyph: Color = Rally.cream
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: size * 0.36, weight: .black))
            .foregroundStyle(glyph)
            .frame(width: size, height: size)
            .rallyMisprint(Circle(), fill: fill, outline: size > 70 ? 3 : 2.5,
                           registration: configuration.isPressed ? 0.3 : 1)
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(Rectangle())
            .modifier(RallySquash(pressed: configuration.isPressed))
    }
}

struct RallyPillButtonStyle: ButtonStyle {
    var isActive = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .themedFont(.pillLabel, theme: .rally)
            .foregroundStyle(isActive ? Rally.decalNavy : Rally.ink)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(minHeight: 44)
            .rallyMisprint(Capsule(), fill: isActive ? AnyShapeStyle(Rally.marigold) : AnyShapeStyle(Rally.card),
                           outline: 2.5, registration: configuration.isPressed ? 0.3 : 1)
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(Rectangle())
            .modifier(RallySquash(pressed: configuration.isPressed))
    }
}

struct RallyBadgeButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .themedFont(.controlGlyph, theme: .rally)
            .foregroundStyle(Rally.ink)
            .frame(width: 44, height: 44)
            .rallyMisprint(Circle(), outline: 2.5, registration: configuration.isPressed ? 0.3 : 0.8)
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Rectangle())
            .modifier(RallySquash(pressed: configuration.isPressed))
    }
}

struct RallyFormStyle: ViewModifier {
    let theme: AppTheme

    func body(content: Content) -> some View {
        if theme == .rally {
            content
                .scrollContentBackground(.hidden)
                .background(RallyPaper())
                .tint(Rally.accentText)
                .foregroundStyle(Rally.ink, Rally.inkSoft)
        } else {
            content
        }
    }
}

struct RallyRowBackground: ViewModifier {
    let theme: AppTheme

    func body(content: Content) -> some View {
        if theme == .rally {
            content.listRowBackground(Rally.card)
        } else {
            content
        }
    }
}

extension View {
    func rallyForm(_ theme: AppTheme) -> some View { modifier(RallyFormStyle(theme: theme)) }
    func rallyRows(_ theme: AppTheme) -> some View { modifier(RallyRowBackground(theme: theme)) }
}
