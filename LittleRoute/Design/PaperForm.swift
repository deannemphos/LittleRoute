import SwiftUI
import UIKit

/// System forms on paper, for Settings.
extension View {
    func paperForm() -> some View {
        scrollContentBackground(.hidden)
            .background(Palette.paper.ground.ignoresSafeArea())
            .font(TypeStyle.body.font)
            .foregroundStyle(Palette.paper.ink)
            .tint(Palette.paper.ink)
            .toggleStyle(PaperToggleStyle())
            .preferredColorScheme(Palette.paper.colorScheme)
    }

    func paperRows() -> some View {
        listRowBackground(Palette.paper.art)
    }
}

/// The knob is always white, so a switch cannot turn white with the ink on night paper.
private struct PaperToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration)
            .toggleStyle(.switch)
            .tint(Palette.paper.isDark ? Palette.paper.accent : Palette.paper.ink)
    }
}

enum PaperBars {
    /// Navigation and tab bars take UIKit fonts only.
    @MainActor
    static func install() {
        func font(_ style: TypeStyle, _ textStyle: UIFont.TextStyle) -> UIFont {
            guard let font = UIFont(name: style.weight.rawValue, size: style.size) else {
                return .preferredFont(forTextStyle: textStyle)
            }
            return UIFontMetrics(forTextStyle: textStyle).scaledFont(for: font)
        }
        let bar = UINavigationBar.appearance()
        bar.largeTitleTextAttributes = [.font: font(.display, .largeTitle)]
        bar.titleTextAttributes = [.font: font(.heading, .title3)]
        for state in [UIControl.State.normal, .highlighted, .disabled] {
            UIBarButtonItem.appearance().setTitleTextAttributes([.font: font(.label, .subheadline)], for: state)
            UITabBarItem.appearance().setTitleTextAttributes([.font: font(.caption, .footnote)], for: state)
        }
    }
}
