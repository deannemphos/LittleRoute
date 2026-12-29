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

    var body: some View {
        Color.clear
            .overlay {
                Image(style.asset(for: context)).resizable().scaledToFill()
            }
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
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
