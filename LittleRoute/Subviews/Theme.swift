import SwiftUI

extension Font {
    static let routeWordmark = Font.custom("Syne-ExtraBold", size: 29, relativeTo: .largeTitle)
    static let routeTitle = Font.custom("Syne-Bold", size: 33, relativeTo: .largeTitle)
}

extension EnvironmentValues {
    @Entry var effectsEnabled = true
}

enum AppTheme: String, CaseIterable {
    case cherry = "Cherry"
    case lemon = "Lemon"
    case paper = "Paper"
    case lime = "Lime"

    static let storageKey = "appTheme"
    static let defaultTheme = AppTheme.cherry

    static func current(from value: String) -> Self {
        switch value {
        case "Minimal": .paper
        case "Y2K": .lemon
        default: Self(rawValue: value) ?? defaultTheme
        }
    }

    var paperColor: Color {
        switch self {
        case .cherry: Color(red: 1, green: 0.205, blue: 0.18)
        case .lemon: Color(red: 1, green: 0.88, blue: 0.24)
        case .paper: Color(red: 0.965, green: 0.96, blue: 0.975)
        case .lime: Color(red: 0.73, green: 0.96, blue: 0.16)
        }
    }
}

extension View {
    func routeGlass<S: Shape>(in shape: S, tint: Color = .white.opacity(0.3)) -> some View {
        modifier(RouteGlass(shape: shape, tint: tint))
    }

    func paperForm(_ theme: AppTheme) -> some View {
        scrollContentBackground(.hidden)
            .background(theme.paperColor.ignoresSafeArea())
            .tint(.black)
    }

    func paperRows(_ theme: AppTheme) -> some View {
        listRowBackground(Color.white.opacity(theme == .paper ? 1 : 0.62))
    }
}

private struct RouteGlass<S: Shape>: ViewModifier {
    let shape: S
    let tint: Color
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.effectsEnabled) private var effectsEnabled

    func body(content: Content) -> some View {
        if reduceTransparency || !effectsEnabled {
            content.background(tint, in: shape).background(.white, in: shape)
        } else if #available(iOS 26.0, *) {
            content.glassEffect(.regular.tint(tint).interactive(), in: shape)
        } else {
            content.background(tint, in: shape)
                .background(.thinMaterial, in: shape)
                .background(shape.fill(.black.opacity(0.12)).blur(radius: 5).offset(y: 2))
        }
    }
}

struct PlayerButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.effectsEnabled) private var effectsEnabled
    @Environment(\.isEnabled) private var enabled
    var pressedScale: CGFloat = 0.88

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let animate = effectsEnabled && !reduceMotion
        configuration.label
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .opacity(enabled ? (pressed ? 0.68 : 1) : 0.38)
            .scaleEffect(pressed && animate ? pressedScale : 1)
            .animation(animate ? (pressed ? .easeOut(duration: 0.07) : .spring(duration: 0.24, bounce: 0.32)) : nil,
                       value: pressed)
    }
}
