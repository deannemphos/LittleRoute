import SwiftUI

/// The art behind the player. Transparent, so the ground shows through and fades with it.
struct Backdrop: View {
    let context: MusicContext

    var body: some View {
        Color.clear
            .overlay {
                Image("background-\(context.storageKey)").resizable().scaledToFill()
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
