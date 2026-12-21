import SwiftUI

/// Shared 24-point grid, with clipped corners and heavy, square-ended strokes.
struct RouteIcon: View {
    enum Mark {
        case add, settings, library, queue, map, expand, location, lock
        case previous, play, pause, next, shuffle, loop, loopOne
        case close, more, tag, sort, playing
    }

    let mark: Mark
    let size: CGFloat

    init(_ mark: Mark, size: CGFloat = 24) {
        self.mark = mark
        self.size = size
    }

    var body: some View {
        Canvas { context, bounds in
            context.scaleBy(x: bounds.width / 24, y: bounds.height / 24)
            func draw(_ points: [(CGFloat, CGFloat)], stroke: CGFloat = 0) {
                var path = Path()
                path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
                if stroke > 0 {
                    context.stroke(path, with: .foreground, style: StrokeStyle(lineWidth: stroke, lineJoin: .round))
                } else {
                    path.closeSubpath()
                    context.fill(path, with: .foreground)
                }
            }
            func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
                context.fill(Path(CGRect(x: x, y: y, width: w, height: h)), with: .foreground)
            }
            switch mark {
            case .add:
                bar(10, 2, 4, 20)
                bar(2, 10, 20, 4)
            case .settings:
                for (x, y) in [(7, 5), (17, 12), (10, 19)] {
                    bar(1, CGFloat(y) - 1, 22, 2)
                    bar(CGFloat(x - 3), CGFloat(y - 3), 6, 6)
                }
            case .library:
                bar(1, 3, 5, 18)
                bar(8, 3, 4, 18)
                draw([(13, 5), (18, 3), (23, 20), (18, 22)])
            case .queue:
                draw([(1, 3), (9, 8), (1, 13)])
                bar(11, 3, 12, 3.5)
                bar(11, 10, 12, 3.5)
                bar(1, 17, 22, 3.5)
            case .map:
                draw([(1, 5), (7, 2), (7, 19), (1, 22)])
                draw([(9, 2), (15, 5), (15, 22), (9, 19)])
                draw([(17, 5), (23, 2), (23, 19), (17, 22)])
            case .expand:
                draw([(3, 13), (3, 21), (11, 21)], stroke: 3)
                draw([(13, 3), (21, 3), (21, 11)], stroke: 3)
                draw([(4, 20), (20, 4)], stroke: 3)
            case .location:
                draw([(1, 11), (23, 1), (13, 23), (10, 14)])
            case .lock:
                draw([(6, 12), (6, 6), (9, 3), (15, 3), (18, 6), (18, 12)], stroke: 3)
                bar(3, 10, 18, 12)
            case .play:
                draw([(3, 1), (22, 11), (22, 13), (3, 23)])
            case .pause:
                bar(3, 2, 7, 20)
                bar(14, 2, 7, 20)
            case .previous, .next:
                if mark == .previous {
                    context.translateBy(x: 24, y: 0)
                    context.scaleBy(x: -1, y: 1)
                }
                draw([(1, 4), (12, 11), (12, 4), (24, 12), (12, 20), (12, 13), (1, 20)])
            case .shuffle:
                draw([(1, 18), (6, 18), (16, 6), (20, 6)], stroke: 3)
                draw([(1, 6), (6, 6), (9, 9)], stroke: 3)
                draw([(13, 14), (16, 18), (20, 18)], stroke: 3)
                for y: CGFloat in [6, 18] { draw([(18, y - 5), (24, y), (18, y + 5)]) }
            case .loop, .loopOne:
                draw([(3, 14), (3, 9), (6, 6), (18, 6)], stroke: 3)
                draw([(16, 1), (23, 6), (16, 11)])
                draw([(21, 10), (21, 15), (18, 18), (6, 18)], stroke: 3)
                draw([(8, 13), (1, 18), (8, 23)])
                if mark == .loopOne { draw([(10, 11), (12.5, 10), (12.5, 15)], stroke: 2) }
            case .close:
                draw([(4, 4), (20, 20)], stroke: 3.5)
                draw([(4, 20), (20, 4)], stroke: 3.5)
            case .more:
                for x: CGFloat in [2, 10, 18] { bar(x, 10, 4, 4) }
            case .tag:
                draw([(3, 3), (13, 3), (22, 12), (12, 22), (3, 13), (3, 2)], stroke: 2.5)
                bar(7, 7, 3, 3)
            case .sort:
                bar(5, 6, 3, 15)
                draw([(1, 9), (6.5, 2), (12, 9)])
                bar(16, 3, 3, 15)
                draw([(12, 15), (17.5, 22), (23, 15)])
            case .playing:
                bar(2, 10, 5, 11)
                bar(10, 2, 5, 19)
                bar(18, 6, 5, 15)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
