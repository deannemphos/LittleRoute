import CoreGraphics
import Testing
@testable import LittleRoute

struct BubblePackingTests {
    private let size = CGSize(width: 393, height: 398)
    private let sample: [MusicContext: Int] = [
        .beach: 7, .water: 3, .all: 3, .driving: 4, .city: 4, .nightlife: 4, .street: 1, .rainy: 2, .park: 4,
        .restaurant: 3, .town: 3, .gym: 2, .mountain: 2, .home: 3, .work: 2, .traveling: 3, .store: 1, .snowy: 1
    ]

    private func expectPacked(_ bubbles: [BubblePacking.Bubble], in size: CGSize) {
        #expect(Set(bubbles.map(\.context)) == Set(MusicContext.allCases))
        #expect(bubbles.count == MusicContext.allCases.count)
        for (index, bubble) in bubbles.enumerated() {
            #expect(bubble.radius >= BubblePacking.minimumRadius && bubble.radius <= BubblePacking.maximumRadius)
            let frame = CGRect(x: bubble.center.x - bubble.radius, y: bubble.center.y - bubble.radius,
                               width: bubble.radius * 2, height: bubble.radius * 2)
            #expect(CGRect(origin: .zero, size: size).contains(frame), "\(bubble.context)")
            for other in bubbles[(index + 1)...] {
                let distance = hypot(bubble.center.x - other.center.x, bubble.center.y - other.center.y)
                #expect(distance >= bubble.radius + other.radius, "\(bubble.context) overlaps \(other.context)")
            }
        }
    }

    /// Reference values from the design system's own `packBubbles`.
    @Test func matchesTheDesignForItsSampleLibrary() throws {
        let bubbles = BubblePacking.pack(sample, in: size)
        expectPacked(bubbles, in: size)
        let expected: [(MusicContext, CGFloat, CGFloat, CGFloat)] = [
            (.beach, 38.933, 196.5, 186.781), (.park, 34.8, 214.168, 263.506), (.city, 34.8, 125.794, 152.148),
            (.traveling, 33.085, 324.852, 164.106), (.store, 28.4, 212.584, 331.731), (.snowy, 28.4, 61.524, 129.331)
        ]
        for (context, radius, x, y) in expected {
            let bubble = try #require(bubbles.first { $0.context == context })
            #expect(abs(bubble.radius - radius) < 0.01, "\(context)")
            #expect(abs(bubble.center.x - x) < 0.01 && abs(bubble.center.y - y) < 0.01, "\(context)")
        }
    }

    @Test func anEmptyLibraryKeepsEveryContextTappable() {
        let bubbles = BubblePacking.pack([:], in: size)
        expectPacked(bubbles, in: size)
        #expect(bubbles.allSatisfy { $0.radius == 22 })
    }

    @Test func moreSongsMeanABiggerBubbleInTheMiddle() throws {
        let bubbles = BubblePacking.pack([.snowy: 9, .park: 4], in: size)
        let first = try #require(bubbles.first)
        #expect(first.context == .snowy)
        #expect(bubbles[1].context == .park && bubbles[1].radius < first.radius)
        #expect(bubbles[2].radius < bubbles[1].radius)
    }

    @Test(arguments: [CGSize(width: 375, height: 300), CGSize(width: 440, height: 459), CGSize(width: 500, height: 520)])
    func largeLibrariesStillFit(size: CGSize) {
        let counts = Dictionary(uniqueKeysWithValues: MusicContext.allCases.enumerated().map { ($1, ($0 + 1) * 400) })
        expectPacked(BubblePacking.pack(counts, in: size), in: size)
        expectPacked(BubblePacking.pack(sample, in: size), in: size)
    }

    @Test func noRoomNeverLosesAContext() {
        #expect(BubblePacking.pack(sample, in: CGSize(width: 200, height: 60)).count == MusicContext.allCases.count)
        #expect(BubblePacking.pack(sample, in: .zero).isEmpty)
    }
}
