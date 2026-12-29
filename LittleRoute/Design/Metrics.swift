import SwiftUI

enum Space {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let gutter: CGFloat = 10
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let margin: CGFloat = 20
    static let xl: CGFloat = 28
}

enum Radius {
    static let control: CGFloat = 20
    static let card: CGFloat = 24
    static let panel: CGFloat = 34
}

enum Size {
    static let hit: CGFloat = 44
    static let scrubber: CGFloat = 32
    static let character: CGFloat = 48
    static let mapCharacter: CGFloat = 32
    static let map: CGFloat = 190
    static let record: CGFloat = 228
    static let content: CGFloat = 460
}

/// The layout for an iPhone Duo, mostly for when it is open.
enum Unfolded {
    /// The strip on the right, under the clock, that is kept for buttons.
    static let sideWidth: CGFloat = 84
    /// Keeps buttons on the edge clear of the screen's rounded corner.
    static let corner: CGFloat = 72

    /// An iPhone Duo, open or closed. Other iPhones are at most 440pt on their short side.
    static func isDuo(_ screen: CGSize, isPhone: Bool) -> Bool {
        isPhone && min(screen.width, screen.height) >= 460
    }

    /// A third of an open Duo for the queue, or nil on any other screen.
    static func queueWidth(in screen: CGSize, isPhone: Bool) -> CGFloat? {
        isPhone && min(screen.width, screen.height) >= 560 ? screen.width / 3 : nil
    }
}

enum Motion {
    static let context = Animation.easeInOut(duration: 0.6)
    static let bubble = Animation.timingCurve(0.4, 0, 0.2, 1, duration: 0.5)
    static let slide = Animation.timingCurve(0.3, 1.3, 0.5, 1, duration: 0.5)
    static let swell = Animation.timingCurve(0.3, 1.5, 0.5, 1, duration: 0.22)
}
