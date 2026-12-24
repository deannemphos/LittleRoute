import SwiftUI

/// A context's icon on a colored disc.
struct ContextBubble: View {
    let context: MusicContext
    let size: CGFloat
    @Environment(\.palette) private var surroundings

    var body: some View {
        let fill = context.palette.fill(on: surroundings)
        ContextIcon(context: context, size: (size * 0.46).rounded())
            .foregroundStyle(context.palette.ink)
            .frame(width: size, height: size)
            .surface(fill, glass: fill, glassOpacity: 0.74, in: Circle())
            .environment(\.palette, context.palette)
    }
}
