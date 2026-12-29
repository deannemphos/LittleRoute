import SwiftUI

/// The shared frame of the player, first launch and the first import: ground and art behind,
/// the disc and sometimes the character on top, and a deck of controls along the bottom.
struct PlayerScreen<Disc: View, Deck: View>: View {
    let context: MusicContext
    /// The character in the corner, or nil when the disc already shows it.
    let pose: Character.Pose?
    var onSettings: (() -> Void)?
    /// Set only while the context is held.
    var onRelease: (() -> Void)?
    @ViewBuilder let disc: Disc
    /// Receives the height for control squares, or nil when they can be true squares.
    @ViewBuilder let deck: (CGFloat?) -> Deck
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isDuo) private var isDuo

    var body: some View {
        let palette = context.palette
        let corner = typeSize.isAccessibilitySize
            ? AnyLayout(HStackLayout(alignment: .top, spacing: Space.s))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: Space.s))
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                disc.padding(.top, isDuo ? Space.xl : Space.xs)
                HStack(alignment: .top) {
                    corner {
                        if let pose { Character(pose: pose) }
                        if let onRelease {
                            IconButton(icon: .lock, label: "Held in \(context.displayName)", filled: true, action: onRelease)
                                .accessibilityHint("Follow my location")
                                .accessibilityIdentifier("releaseHold")
                                .transition(.opacity)
                        }
                    }
                    .animation(reduceMotion ? nil : Motion.context, value: onRelease == nil)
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
        .padding(.bottom, Space.margin)
        .frame(maxWidth: Size.content)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(edges: .bottom)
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

    private static var noteHeight: CGFloat { 2 * Size.hit + Size.scrubber }

    var body: some View {
        VStack(spacing: Space.s) {
            VStack(spacing: Space.s) { note }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: Self.noteHeight, idealHeight: Self.noteHeight, alignment: .top)
                .fixedSize(horizontal: false, vertical: true)
            SquareRow(height: height) { square.squareSpan(3) }
            Color.clear.frame(height: Size.hit)
        }
    }
}
