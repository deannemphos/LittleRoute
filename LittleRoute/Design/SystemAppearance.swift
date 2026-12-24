import UIKit
import Observation

/// Light or dark as set on the device. A screen's own color scheme overrides its window, never the scene read here.
@MainActor
@Observable
final class SystemAppearance: NSObject {
    static let shared = SystemAppearance()

    private(set) var isDark = false

    private override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(connected(_:)), name: UIScene.willConnectNotification, object: nil)
        center.addObserver(self, selector: #selector(activated(_:)), name: UIScene.didActivateNotification, object: nil)
    }

    /// Call before the first scene connects.
    static func start() { _ = shared }

    @objc private func connected(_ notification: Notification) {
        guard let scene = notification.object as? UIWindowScene else { return }
        read(scene)
        scene.registerForTraitChanges([UITraitUserInterfaceStyle.self]) { [weak self] (scene: UIWindowScene, _: UITraitCollection) in
            self?.read(scene)
        }
    }

    @objc private func activated(_ notification: Notification) {
        if let scene = notification.object as? UIWindowScene { read(scene) }
    }

    private func read(_ scene: UIWindowScene) {
        let dark = scene.traitCollection.userInterfaceStyle == .dark
        if dark != isDark { isDark = dark }
    }
}
