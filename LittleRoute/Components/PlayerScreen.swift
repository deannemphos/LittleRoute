import SwiftUI

/// The shared frame of the player, first launch and the first import: ground and art behind,
/// the character and the disc on top, and a deck of controls along the bottom.
struct PlayerScreen<Disc: View, Deck: View>: View {
    let context: MusicContext
    let pose: Character.Pose
    var onSettings: (() -> Void)?
    @ViewBuilder let disc: Disc
    /// Receives the height for control squares, or nil when they can be true squares.
    @ViewBuilder let deck: (CGFloat?) -> Deck
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let palette = context.palette
        GeometryReader { proxy in
            VStack(spacing: 0) {
                ZStack(alignment: .top) {
                    disc.padding(.top, Space.xs)
                    HStack(alignment: .top) {
                        Character(pose: pose)
                        Spacer()
                        if let onSettings {
                            IconButton(icon: .settings, label: "Settings", action: onSettings)
                                .padding(.trailing, -Space.gutter)
                                .accessibilityIdentifier("openSettings")
                        }
                    }
                }
                Spacer(minLength: Space.s).layoutPriority(-1)
                deck(typeSize.isAccessibilitySize ? 76 : nil).layoutPriority(1)
            }
            .padding(.horizontal, Space.margin)
            .padding(.bottom, proxy.safeAreaInsets.bottom > 0 ? 30 : Space.margin)
            .frame(maxWidth: Size.content)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea(edges: .bottom)
        }
        .background {
            ZStack {
                palette.ground
                Backdrop(context: context).id(context).transition(.opacity)
            }
            .ignoresSafeArea()
        }
        .foregroundStyle(palette.ink)
        .tint(palette.ink)
        .environment(\.palette, palette)
        .animation(reduceMotion ? nil : Motion.context, value: context)
        .preferredColorScheme(palette.colorScheme)
    }
}

/// A deck with words where the song would be and one wide square where the transport would be,
/// so nothing moves between first launch, importing and playing.
struct NoteDeck<Note: View, Square: View>: View {
    let height: CGFloat?
    @ViewBuilder let note: Note
    @ViewBuilder let square: Square

    private static var noteHeight: CGFloat { 3 * Size.hit + 2 * Space.s }

    var body: some View {
        VStack(spacing: Space.s) {
            VStack(spacing: Space.s) { note }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: Self.noteHeight, idealHeight: Self.noteHeight, alignment: .top)
                .fixedSize(horizontal: false, vertical: true)
            SquareRow(height: height) { square.squareSpan(3) }
            Color.clear.frame(height: Size.hit).padding(.top, Space.s)
        }
    }
}
