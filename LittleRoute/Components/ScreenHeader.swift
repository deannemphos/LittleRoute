import SwiftUI

/// Back on the left, actions on the right, and the screen's name set large beneath.
struct ScreenHeader<Actions: View>: View {
    var title: String?
    let onBack: () -> Void
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                IconButton(icon: .back, label: "Back", action: onBack)
                Spacer()
                actions
            }
            .padding(.horizontal, -Space.gutter)
            if let title { ScreenTitle(title) }
        }
        .padding(.horizontal, Space.margin)
    }
}

extension ScreenHeader where Actions == EmptyView {
    init(title: String? = nil, onBack: @escaping () -> Void) {
        self.init(title: title, onBack: onBack) { EmptyView() }
    }
}

struct ScreenTitle: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title).type(.display)
            .lineLimit(1).minimumScaleFactor(0.5)
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// Fills the screen with a palette and passes it down.
    func screen(_ palette: Palette, colorScheme: ColorScheme? = nil, swipesBack: Bool = true) -> some View {
        foregroundStyle(palette.ink)
            .tint(palette.ink)
            .background(palette.ground.ignoresSafeArea())
            .environment(\.palette, palette)
            .preferredColorScheme(colorScheme ?? palette.colorScheme)
            .toolbarVisibility(.hidden, for: .navigationBar)
            .background { SwipeBack(isEnabled: swipesBack).accessibilityHidden(true) }
    }
}
