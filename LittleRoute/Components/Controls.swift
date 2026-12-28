import SwiftUI

/// One icon in a 44pt target. `label` is spoken, never shown.
struct IconButton: View {
    let icon: Icon.Name
    let label: LocalizedStringKey
    var filled = false
    /// Set for toggles only.
    var isOn: Bool?
    let action: () -> Void
    @Environment(\.palette) private var palette
    @State private var presses = 0

    var body: some View {
        Button {
            presses += 1
            action()
        } label: {
            Icon(icon, trigger: presses)
                .foregroundStyle(isOn == false ? palette.sub : palette.ink)
                .frame(width: Size.hit, height: Size.hit)
                .overlay(alignment: .bottom) {
                    if isOn == true {
                        Circle().fill(palette.ink).frame(width: 5, height: 5).padding(.bottom, 2)
                    }
                }
                .modifier(ButtonFill(filled: filled))
        }
        .buttonStyle(PlayerButtonStyle())
        .accessibilityLabel(label)
        .accessibilityValue(isOn.map { $0 ? "On" : "Off" } ?? "")
        .accessibilityAddTraits(isOn == nil ? [] : .isToggle)
        .accessibilityShowsLargeContentViewer { Text(label) }
    }
}

/// The fill behind an icon. In `EdgeButtons` it is always there, and flat on the side that touches the screen's edge.
struct ButtonFill: ViewModifier {
    var filled = false
    @Environment(\.onScreenEdge) private var onScreenEdge

    func body(content: Content) -> some View {
        if onScreenEdge {
            content.surface(in: UnevenRoundedRectangle(topLeadingRadius: Radius.control,
                                                       bottomLeadingRadius: Radius.control))
        } else if filled {
            content.surface(in: RoundedRectangle(cornerRadius: Radius.control))
        } else {
            content
        }
    }
}

/// Buttons stacked on the right edge of an open iPhone Duo. They move up for the keyboard.
struct EdgeButtons<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: Space.m) { content }
            .environment(\.onScreenEdge, true)
            .padding(.bottom, Unfolded.corner)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .ignoresSafeArea(.container)
    }
}

extension EnvironmentValues {
    @Entry fileprivate var onScreenEdge = false
    /// Set while an iPhone Duo is open: the padding that keeps content clear of `EdgeButtons`.
    @Entry var edgePadding: CGFloat?
    /// True on an iPhone Duo, open or closed.
    @Entry var isDuo = false
}

/// A control square. In a `SquareRow` it can stretch over two or three columns.
struct ActionSquare: View {
    let icon: Icon.Name
    let label: LocalizedStringKey
    var primary = false
    let action: () -> Void
    @Environment(\.palette) private var palette
    @Environment(\.surface) private var surface
    @State private var presses = 0

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.control)
        Button {
            presses += 1
            action()
        } label: {
            Icon(icon, size: 28, trigger: presses)
                .foregroundStyle(primary && surface == .solid ? palette.ground : palette.ink)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .surface(primary ? \.ink : \.tone, in: shape)
        }
        .buttonStyle(PlayerButtonStyle(haptic: true))
        .accessibilityLabel(label)
        .accessibilityShowsLargeContentViewer { Text(label) }
    }
}

/// Three equal columns. Every child is one square tall, however many columns it spans.
struct SquareRow: Layout {
    var height: CGFloat?

    private struct Span: LayoutValueKey { static let defaultValue = 1 }

    fileprivate static func span(_ columns: Int, _ view: some View) -> some View {
        view.layoutValue(key: Span.self, value: columns)
    }

    private func column(_ width: CGFloat) -> CGFloat { max(0, (width - 2 * Space.gutter) / 3) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 353, height: 0)).width
        return CGSize(width: width, height: height ?? column(width))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let column = column(bounds.width)
        var x = bounds.minX
        for subview in subviews {
            let span = CGFloat(subview[Span.self])
            let width = column * span + Space.gutter * (span - 1)
            subview.place(at: CGPoint(x: x, y: bounds.minY),
                          proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + Space.gutter
        }
    }
}

extension View {
    func squareSpan(_ columns: Int) -> some View { SquareRow.span(columns, self) }
}

struct Transport: View {
    let audio: AudioPlayerManager
    var height: CGFloat?

    var body: some View {
        SquareRow(height: height) {
            ActionSquare(icon: .rewind, label: "Previous song", action: audio.rewind)
            ActionSquare(icon: audio.isPaused ? .play : .pause, label: audio.isPaused ? "Play" : "Pause",
                         action: audio.musicPlayPause)
            ActionSquare(icon: .skip, label: "Next song", action: audio.skip)
        }
    }
}
