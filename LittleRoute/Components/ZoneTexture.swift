import SwiftUI

/// The fine, evenly spaced dither laid over a zone's color. Grain and density vary only
/// between contexts, so zones stay distinguishable without relying on color alone.
struct ZoneTexture: Hashable {
    /// Dot diameter in points.
    enum Grain: CGFloat, CaseIterable {
        case fine = 0.7
        case medium = 1.05
        case coarse = 1.4
    }

    /// Dot spacing in pixels at `scale`. Whole, even steps land every dot on the same
    /// part of a pixel, staggered rows included, so the grain renders evenly.
    enum Density: CGFloat, CaseIterable {
        case dense = 6
        case close = 8
        case open = 10
        case sparse = 12
    }

    let grain: Grain
    let density: Density

    static let scale: CGFloat = 3
    static let strength = 0.6
    /// Even, so the staggered rows meet at the tile's seam.
    static let dotsPerSide = 12

    var spacing: CGFloat { density.rawValue / Self.scale }
    var tile: CGFloat { spacing * CGFloat(Self.dotsPerSide) }

    var dots: [CGPoint] {
        (0..<Self.dotsPerSide).flatMap { row in
            (0..<Self.dotsPerSide).map { column in
                CGPoint(x: (CGFloat(column) + (row.isMultiple(of: 2) ? 0.25 : 0.75)) * spacing,
                        y: (CGFloat(row) + 0.5) * spacing)
            }
        }
    }
}

extension ZoneTexture {
    @MainActor private static var images: [ZoneTexture: Image] = [:]

    /// A seamless tile of white dots on a clear ground.
    @MainActor
    var image: Image {
        if let image = Self.images[self] { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = Self.scale
        format.opaque = false
        let diameter = grain.rawValue
        let rendered = UIGraphicsImageRenderer(size: CGSize(width: tile, height: tile), format: format).image { context in
            UIColor.white.withAlphaComponent(Self.strength).setFill()
            for dot in dots {
                // A dot over the left or right seam is finished on the other side.
                for x in [dot.x - tile, dot.x, dot.x + tile] {
                    context.cgContext.fillEllipse(in: CGRect(x: x - diameter / 2, y: dot.y - diameter / 2,
                                                             width: diameter, height: diameter))
                }
            }
        }
        let image = Image(uiImage: rendered)
        Self.images[self] = image
        return image
    }
}

extension MusicContext {
    /// Three grains and four densities make twelve textures. Contexts found on the map by
    /// themselves never share one; a few that need a custom place do.
    var texture: ZoneTexture {
        switch self {
        case .city: ZoneTexture(grain: .fine, density: .dense)
        case .restaurant: ZoneTexture(grain: .medium, density: .dense)
        case .nightlife: ZoneTexture(grain: .coarse, density: .dense)
        case .beach: ZoneTexture(grain: .fine, density: .close)
        case .store: ZoneTexture(grain: .medium, density: .close)
        case .gym: ZoneTexture(grain: .coarse, density: .close)
        case .water, .town: ZoneTexture(grain: .fine, density: .open)
        case .work: ZoneTexture(grain: .medium, density: .open)
        case .park: ZoneTexture(grain: .coarse, density: .open)
        case .traveling: ZoneTexture(grain: .fine, density: .sparse)
        case .home: ZoneTexture(grain: .medium, density: .sparse)
        case .street, .mountain: ZoneTexture(grain: .coarse, density: .sparse)
        // Never drawn as zones.
        case .all, .driving, .rainy, .snowy: ZoneTexture(grain: .fine, density: .sparse)
        }
    }
}
