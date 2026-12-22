import CoreGraphics

/// Every context as a circle, packed around a centre and sized by its songs.
///
/// Radius grows with the square root of the count, so area reads as songs. The biggest takes the
/// middle and each next one tucks against the pack, nearest the centre. When the pack is too tall
/// growth slows down; nothing drops below a 44pt target.
enum BubblePacking {
    struct Bubble: Equatable {
        let context: MusicContext
        let radius: CGFloat
        let center: CGPoint
    }

    static let minimumRadius: CGFloat = 22
    static let maximumRadius: CGFloat = 64
    static let gap: CGFloat = 5
    /// The first few bubbles tie in many directions around the middle one. Searching from these
    /// settles each tie the way the design's sample does, and the same way every time.
    private static let firstSteps = [0, 13, 24, 34]

    static func pack(_ counts: [MusicContext: Int], in size: CGSize) -> [Bubble] {
        guard size.width > 0, size.height > 0 else { return [] }
        for step in 0...10 {
            if let pack = pack(counts, in: size, growth: 6.4 - 0.6 * CGFloat(step)) { return pack }
        }
        return pack(counts, in: size, growth: 0)
            ?? pack(counts, in: size, growth: 0, heightLimit: .infinity) ?? []
    }

    static func radius(count: Int, growth: CGFloat) -> CGFloat {
        min(maximumRadius, minimumRadius + CGFloat(count).squareRoot() * growth)
    }

    private static func pack(_ counts: [MusicContext: Int], in size: CGSize, growth: CGFloat,
                             heightLimit: CGFloat? = nil) -> [Bubble]? {
        let sizes = MusicContext.allCases.enumerated()
            .map { (index: $0.offset, context: $0.element, radius: radius(count: counts[$0.element] ?? 0, growth: growth)) }
            .sorted { $0.radius == $1.radius ? $0.index < $1.index : $0.radius > $1.radius }
        let squash = max(1, size.width / size.height)
        var placed: [Bubble] = []
        for (order, item) in sizes.enumerated() {
            guard order > 0 else {
                placed.append(Bubble(context: item.context, radius: item.radius, center: .zero))
                continue
            }
            var best: (score: CGFloat, point: CGPoint)?
            let firstStep = order < firstSteps.count ? firstSteps[order] : 0
            for anchor in placed {
                for step in firstStep..<(firstStep + 72) {
                    let angle = CGFloat(step % 72) / 72 * .pi * 2 + CGFloat(order) * 0.21
                    let distance = anchor.radius + item.radius + gap
                    let point = CGPoint(x: anchor.center.x + cos(angle) * distance,
                                        y: anchor.center.y + sin(angle) * distance)
                    guard abs(point.x) + item.radius <= size.width / 2 - 10 else { continue }
                    let score = hypot(point.x / squash, point.y)
                    if let best, score >= best.score - 0.001 { continue }
                    let collides = placed.contains {
                        hypot($0.center.x - point.x, $0.center.y - point.y) < $0.radius + item.radius + gap - 0.01
                    }
                    if !collides { best = (score, point) }
                }
            }
            guard let best else { return nil }
            placed.append(Bubble(context: item.context, radius: item.radius, center: best.point))
        }
        let top = placed.map { $0.center.y - $0.radius }.min() ?? 0
        let bottom = placed.map { $0.center.y + $0.radius }.max() ?? 0
        guard bottom - top <= heightLimit ?? size.height - 8 else { return nil }
        return placed.map {
            Bubble(context: $0.context, radius: $0.radius,
                   center: CGPoint(x: size.width / 2 + $0.center.x,
                                   y: size.height / 2 + $0.center.y - (top + bottom) / 2))
        }
    }
}
