import SwiftUI

extension View {
    /// Fades a vertical scroll view's content at both edges. The top stays solid until it scrolls.
    func fadesAtEdges() -> some View { modifier(ScrollFade()) }
}

private struct ScrollFade: ViewModifier {
    @State private var isScrolled = false

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) {
                $0.contentOffset.y + $0.contentInsets.top > 1
            } action: { _, scrolled in
                withAnimation(.easeOut(duration: 0.2)) { isScrolled = scrolled }
            }
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.black.opacity(isScrolled ? 0 : 1), .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: 24)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 36)
                }
                .ignoresSafeArea(.container, edges: .bottom)
            }
    }
}
