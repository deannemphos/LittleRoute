import SwiftUI

/// Which version of the art shows behind the player. Contexts without a 3D version keep the original.
enum BackgroundStyle: String, CaseIterable {
    case original = "Original"
    case flat = "3D"
    case outlined = "3D with Outlines"

    static let key = "backgroundStyle"
    static let contextsIn3D: Set<MusicContext> = [.all, .home, .restaurant, .town, .work]

    func asset(for context: MusicContext) -> String {
        switch self {
        case .flat where Self.contextsIn3D.contains(context): "background-flat-\(context.storageKey)"
        case .outlined where Self.contextsIn3D.contains(context): "background-outlined-\(context.storageKey)"
        default: "background-\(context.storageKey)"
        }
    }
}

/// The art behind the player. Transparent, so the ground shows through and fades with it.
struct Backdrop: View {
    let context: MusicContext
    @AppStorage(BackgroundStyle.key) private var style = BackgroundStyle.original
    @AppStorage(PulseRing.key) private var pulsesWithMusic = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.effectsEnabled) private var effectsEnabled

    var body: some View {
        let asset = style.asset(for: context)
        Color.clear
            .overlay {
                Image(asset).resizable().scaledToFill()
                    .overlay {
                        if pulsesWithMusic && !reduceMotion && effectsEnabled { Glow(background: asset) }
                    }
            }
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Bright cutouts of the background's lit areas, laid exactly over them.
struct Glow: View {
    enum Part: String, CaseIterable {
        /// Fades in with the music.
        case glow
        /// Grows with the music. Only the radio's speaker.
        case swell

        func asset(for background: String) -> String {
            background.replacingOccurrences(of: "background", with: rawValue)
        }
    }

    let background: String

    var body: some View {
        GeometryReader { proxy in
            ForEach(Part.allCases, id: \.self) { part in
                let asset = part.asset(for: background)
                if let frame = GlowFrames.all[asset] {
                    Cutout(asset: asset, part: part)
                        .frame(width: frame.width * proxy.size.width, height: frame.height * proxy.size.height)
                        .position(x: frame.midX * proxy.size.width, y: frame.midY * proxy.size.height)
                }
            }
        }
    }

    /// The only view here that reads the level, so nothing else updates with it.
    private struct Cutout: View {
        static let brightness = 0.8
        static let growth = 0.06

        let asset: String
        let part: Part
        private let graph = AudioGraph.shared

        var body: some View {
            Image(asset).resizable()
                .scaleEffect(part == .swell ? 1 + Self.growth * graph.level : 1)
                .opacity(part == .glow ? Self.brightness * graph.level : 1)
                .animation(.linear(duration: 0.08), value: graph.level)
        }
    }
}

struct Character: View {
    enum Pose: Equatable {
        case at(MusicContext), waiting, carrying

        var asset: String {
            switch self {
            case .at(let context): context.storageKey
            case .waiting: "waiting"
            case .carrying: "carrying"
            }
        }
    }

    let pose: Pose
    var size = Size.character

    var body: some View {
        Image("character-\(pose.asset)").interpolation(.none).resizable()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
