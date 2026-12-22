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

enum Motion {
    static let context = Animation.easeInOut(duration: 0.6)
    static let bubble = Animation.timingCurve(0.4, 0, 0.2, 1, duration: 0.5)
    static let slide = Animation.timingCurve(0.3, 1.3, 0.5, 1, duration: 0.5)
    static let swell = Animation.timingCurve(0.3, 1.5, 0.5, 1, duration: 0.22)
}
