import SwiftUI

enum Surface {
    case solid, glass

    /// The Settings switch that picks what every filled control is made of.
    /// The Contexts selection panel is glass either way.
    static let glassKey = "liquidGlass"
}

extension EnvironmentValues {
    @Entry var surface = Surface.solid
    @Entry var effectsEnabled = true
}

extension View {
    /// `solid` is the flat fill; `glass` the tint of the alternate.
    func surface(_ solid: KeyPath<Palette, Color> = \.tone, glass: KeyPath<Palette, Color> = \.art,
                 glassOpacity: Double = 0.26, in shape: some Shape) -> some View {
        modifier(SurfaceFill(solid: solid, glass: glass, glassOpacity: glassOpacity, shape: shape))
    }

    func routeGlass(in shape: some Shape, tint: Color) -> some View {
        modifier(RouteGlass(shape: shape, tint: tint))
    }
}

private struct SurfaceFill<S: Shape>: ViewModifier {
    let solid: KeyPath<Palette, Color>
    let glass: KeyPath<Palette, Color>
    let glassOpacity: Double
    let shape: S
    @Environment(\.surface) private var surface
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.effectsEnabled) private var effectsEnabled

    func body(content: Content) -> some View {
        if surface == .solid || reduceTransparency || !effectsEnabled {
            content.background(palette[keyPath: solid], in: shape)
        } else {
            content.routeGlass(in: shape, tint: palette[keyPath: glass].opacity(glassOpacity))
        }
    }
}

private struct RouteGlass<S: Shape>: ViewModifier {
    let shape: S
    let tint: Color

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.tint(tint).interactive(), in: shape)
        } else {
            content
                .background {
                    shape.fill(tint.shadow(.inner(color: .white.opacity(0.75), radius: 5, y: 4))
                        .shadow(.inner(color: .white.opacity(0.4), radius: 6, y: -4)))
                }
                .background(.ultraThinMaterial, in: shape)
        }
    }
}

struct PlayerButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.effectsEnabled) private var effectsEnabled
    @Environment(\.isEnabled) private var enabled
    var haptic = false
    var dimsWhenDisabled = true

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let animate = effectsEnabled && !reduceMotion
        configuration.label
            .frame(minWidth: Size.hit, minHeight: Size.hit)
            .contentShape(Rectangle())
            .opacity(enabled || !dimsWhenDisabled ? 1 : 0.4)
            .scaleEffect(pressed && animate ? 0.94 : 1)
            .animation(animate ? (pressed ? .easeOut(duration: 0.07) : .spring(duration: 0.24, bounce: 0.32)) : nil,
                       value: pressed)
            .sensoryFeedback(.impact(weight: .light), trigger: pressed) { _, now in haptic && now }
    }
}
