import SwiftUI
import MapKit

/// The live map, round, on top of the spinning cover. The listener is always the exact centre.
struct MapDisc: View {
    let detector: ContextDetector
    let location: CLLocation?
    let context: MusicContext
    let song: Song?
    let spinning: Bool
    let action: () -> Void

    var body: some View {
        DiscButton(label: "Open map", value: context.displayName, action: action) { size in
            Cover(song: song, size: size, spinning: spinning)
            ZoneMap(detector: detector, location: location)
                .frame(width: size * Size.map / Size.record, height: size * Size.map / Size.record)
                .clipShape(Circle())
        }
    }
}

/// The record before there is a map: a pin that asks for location, or just the blank record.
struct BlankDisc: View {
    var song: Song?
    var spinning = false
    var onLocate: (() -> Void)?
    @Environment(\.palette) private var palette

    var body: some View {
        if let onLocate {
            DiscButton(label: "Use my location", value: "", action: onLocate, content: record)
        } else {
            DiscFrame(content: record).accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func record(_ size: CGFloat) -> some View {
        let unit = size / Size.record
        if let song {
            Cover(song: song, size: size, spinning: spinning)
        } else {
            Circle().fill(palette.shade)
        }
        Circle().fill(palette.art).frame(width: Size.map * unit, height: Size.map * unit)
        if onLocate == nil {
            Circle().fill(palette.ground).frame(width: 24 * unit, height: 24 * unit)
        } else {
            Icon(.locate, size: 44).foregroundStyle(palette.ink)
        }
    }
}

/// Up to 228pt across, shrinking only where a small screen has no room.
struct DiscFrame<Content: View>: View {
    @ViewBuilder let content: (CGFloat) -> Content

    var body: some View {
        GeometryReader { proxy in
            ZStack { content(min(proxy.size.width, proxy.size.height)) }
                .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: Size.record, maxHeight: Size.record)
    }
}

private struct DiscButton<Content: View>: View {
    let label: LocalizedStringKey
    let value: String
    let action: () -> Void
    @ViewBuilder let content: (CGFloat) -> Content

    var body: some View {
        Button(action: action) {
            DiscFrame(content: content).contentShape(Circle())
        }
        .buttonStyle(PlayerButtonStyle())
        .accessibilityLabel(label)
        .accessibilityValue(value)
        .accessibilityIdentifier("mapDisc")
    }
}

private struct ZoneMap: View {
    let detector: ContextDetector
    let location: CLLocation?
    @Environment(\.palette) private var palette

    var body: some View {
        ZStack {
            palette.art
            if let snapshot = detector.snapshot {
                let active = detector.geographicContext
                let candidate = detector.candidateContext
                Canvas { canvas, size in
                    let geometry = snapshot.geometry
                    let bounds = geometry.bounds
                    let scale = max(size.width / (bounds.maxX - bounds.minX),
                                    size.height / (bounds.maxY - bounds.minY))
                    let centre = location.map(snapshot.point) ??
                        .init(x: (bounds.minX + bounds.maxX) / 2, y: (bounds.minY + bounds.maxY) / 2)
                    let contexts = Dictionary(uniqueKeysWithValues: snapshot.regions.map { ($0.id, $0.context) })
                    var entering = Path()
                    for region in geometry.regions {
                        guard let context = contexts[region.id] else { continue }
                        var path = Path()
                        for ring in [region.outline] + region.holes {
                            path.addLines(ring.map {
                                CGPoint(x: size.width / 2 + ($0.x - centre.x) * scale,
                                        y: size.height / 2 - ($0.y - centre.y) * scale)
                            })
                            path.closeSubpath()
                        }
                        if context == active {
                            canvas.fill(path, with: .color(palette.ground), style: FillStyle(eoFill: true))
                        } else if context != .traveling {
                            canvas.fill(path, with: .color(palette.shade.opacity(0.4)), style: FillStyle(eoFill: true))
                        }
                        if context == candidate { entering.addPath(path) }
                    }
                    canvas.stroke(entering, with: .color(palette.ink),
                                  style: StrokeStyle(lineWidth: 1.5, lineJoin: .round, dash: [5, 5]))
                }
            }
            GeometryReader { proxy in
                let unit = proxy.size.width / Size.map
                ZStack {
                    Circle().fill(palette.accent.opacity(0.55)).frame(width: 44 * unit, height: 44 * unit)
                    Circle().fill(.white).frame(width: 20 * unit, height: 20 * unit)
                    Circle().fill(Color.routeBlack).frame(width: 13 * unit, height: 13 * unit)
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
    }
}
