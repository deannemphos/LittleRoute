import SwiftUI
import UIKit

/// UIKit drops the edge swipe when the navigation bar is hidden. This brings it back.
struct SwipeBack: UIViewControllerRepresentable {
    let isEnabled: Bool

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.isEnabled = isEnabled
        controller.claimGesture()
    }

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        var isEnabled = true

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            claimGesture()
        }

        func claimGesture() {
            navigationController?.interactivePopGestureRecognizer?.delegate = self
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            isEnabled && navigationController?.viewControllers.count ?? 0 > 1
        }
    }
}
