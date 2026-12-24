import SwiftUI
import MapKit

/// The live map, round, on top of the spinning cover. The character is always the exact centre.
struct MapDisc: View {
    let detector: ContextDetector
    let location: CLLocation?
    let context: MusicContext
    let song: Song?
    let spinning: Bool
    let ring: SongRing
    let action: () -> Void

    var body: some View {
        DiscButton(label: "Open map", value: context.displayName, action: action) { size in
            Cover(song: song, size: size, spinning: spinning)
            ring.frame(width: size, height: size)
            ZoneMap(detector: detector, location: location, context: context)
                .frame(width: size * Size.map / Size.record, height: size * Size.map / Size.record)
                .clipShape(Circle())
        }
    }
}

/// The record before there is a map: a pin that asks for location, or just the blank record.
struct BlankDisc: View {
    var song: Song?
    var spinning = false
    var ring: SongRing?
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
            ring.frame(width: size, height: size)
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

/// How far through the song, on the cover's rim. Observes the time itself so the map beside it stays still.
struct SongRing: View {
    let audio: AudioPlayerManager
    let scrub: Scrub
    private static let width: CGFloat = 4
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.effectsEnabled) private var effectsEnabled

    var body: some View {
        let progress = Scrub.progress(scrub.time ?? audio.currentTime, of: audio.songLength)
        let glides = scrub.time == nil && !reduceMotion && effectsEnabled
        ZStack {
            Circle().inset(by: Self.width / 2)
                .stroke(palette.ground.opacity(0.5), lineWidth: Self.width)
            Circle().inset(by: Self.width / 2)
                .trim(from: 0, to: progress)
                .stroke(palette.ink.opacity(0.6), style: StrokeStyle(lineWidth: Self.width, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(glides ? .linear(duration: 0.5) : nil, value: progress)
        }
        .accessibilityHidden(true)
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
    let context: MusicContext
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
                    let badge = ZoneIconLayout.badge * size.width / Size.map
                    var icons: [(context: MusicContext, centre: CGPoint)] = []
                    var entering = Path()
                    func place(_ point: ContextZoneGeometry.Point) -> CGPoint {
                        CGPoint(x: size.width / 2 + (point.x - centre.x) * scale,
                                y: size.height / 2 - (point.y - centre.y) * scale)
                    }
                    for region in geometry.regions {
                        guard let context = contexts[region.id] else { continue }
                        var path = Path()
                        for ring in [region.outline] + region.holes {
                            path.addLines(ring.map(place))
                            path.closeSubpath()
                        }
                        if context == active {
                            canvas.fill(path, with: .color(palette.ground), style: FillStyle(eoFill: true))
                        } else if context != .traveling {
                            canvas.fill(path, with: .color(palette.shade.opacity(0.4)), style: FillStyle(eoFill: true))
                        }
                        guard context == active || context != .traveling else {
                            if context == candidate { entering.addPath(path) }
                            continue
                        }
                        canvas.fill(path, with: .tiledImage(context.texture.image,
                                                            origin: place(.init(x: 0, y: 0))),
                                    style: FillStyle(eoFill: true))
                        if let spot = ZoneIconLayout.choose(from: snapshot.iconSpots[region.id] ?? [], centre: centre,
                                                            metersPerPoint: ZoneIconLayout.metersPerPoint(bounds)) {
                            icons.append((context, place(spot)))
                        }
                        if context == candidate { entering.addPath(path) }
                    }
                    canvas.stroke(entering, with: .color(palette.ink),
                                  style: StrokeStyle(lineWidth: 1.5, lineJoin: .round, dash: [5, 5]))
                    for icon in icons {
                        guard let symbol = canvas.resolveSymbol(id: icon.context) else { continue }
                        canvas.draw(symbol, in: CGRect(x: icon.centre.x - badge / 2, y: icon.centre.y - badge / 2,
                                                       width: badge, height: badge))
                    }
                } symbols: {
                    ForEach(Array(Set(snapshot.regions.map(\.context))), id: \.self) { context in
                        ContextIcon(context: context, size: ZoneIconLayout.size)
                            .foregroundStyle(context.palette.ink)
                            .frame(width: ZoneIconLayout.badge, height: ZoneIconLayout.badge)
                            .background(context.palette.ground, in: Circle())
                            .tag(context)
                    }
                }
            }
            GeometryReader { proxy in
                Character(pose: .at(context), size: Size.mapCharacter * proxy.size.width / Size.map)
                    .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
    }
}
