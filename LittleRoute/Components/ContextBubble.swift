import SwiftUI

/// A context as a disc in its own ground, marked by its icon and never by its name.
struct ContextBubble: View {
    let context: MusicContext
    let size: CGFloat

    var body: some View {
        ContextIcon(context: context, size: (size * 0.46).rounded())
            .foregroundStyle(context.palette.ink)
            .frame(width: size, height: size)
            .surface(\.ground, glass: \.ground, glassOpacity: 0.74, in: Circle())
            .environment(\.palette, context.palette)
    }
}
