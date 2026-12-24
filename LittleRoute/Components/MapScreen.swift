import SwiftUI
import SwiftData
import MapKit
import WeatherKit

/// The full map: zones, nearby places, why this music is playing, and the lock.
struct MapScreen: View {
    let detector: ContextDetector
    let audio: AudioPlayerManager
    @Environment(\.dismiss) private var dismiss
    @Environment(LocationHandler.self) private var location
    @Environment(\.modelStoreHealth) private var storeHealth
    @AppStorage(SettingsKey.adaptationEnabled) private var adaptationEnabled = false
    @AppStorage(ContextHold.key) private var contextLocked = false
    @AppStorage(DebugMode.enabledKey) private var debugMode = false
    @AppStorage(DebugMode.contextKey) private var debugContext = ""
    @State private var preview: SongPreview.Subject?

    private var detecting: Bool {
        PlaybackCoordinator.isTesting || (audio.hasLibrarySongs && !storeHealth.isDegraded &&
            AdaptationPolicy(enabled: adaptationEnabled, locked: contextLocked,
                             authorization: location.authorizationStatus,
                             precise: !location.hasReducedAccuracy,
                             forced: DebugMode.forcedContext(enabled: debugMode, key: debugContext)).mode(playing: false) != .off)
    }

    var body: some View {
        let palette = audio.currentContext.palette
        let ranked = detector.zones.sorted { $0.score > $1.score }
        VStack(spacing: 0) {
            Group {
                if detecting {
                    ZonesMap(detector: detector, places: ranked.prefix(8)) { preview = .place($0) }
                        .accessibilityIdentifier("expandedContextMap")
                } else {
                    ContextIcon(context: audio.currentContext, size: 72)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(palette.art)
                }
            }
            .overlay(alignment: .top) { header }
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    MapStatus(detector: detector, audio: audio, location: location, detecting: detecting)
                    if adaptationEnabled {
                        Toggle("Lock current context", isOn: $contextLocked).type(.label)
                            .accessibilityIdentifier("contextLock")
                    }
                    playing
                    if detecting { places(ranked) }
                }
                .padding(Space.margin)
                .frame(maxWidth: Size.content)
                .frame(maxWidth: .infinity)
            }
            .frame(maxHeight: 330)
        }
        .foregroundStyle(palette.ink)
        .background(palette.ground.ignoresSafeArea())
        .tint(palette.isDark ? palette.art : palette.ink)
        .environment(\.palette, palette)
        .preferredColorScheme(palette.colorScheme)
        .sheet(item: $preview) { SongPreview(subject: $0, onHide: detector.hide) }
    }

    private var header: some View {
        HStack(spacing: Space.gutter) {
            IconButton(icon: .back, label: "Back", filled: true) { dismiss() }
            Spacer()
            if detecting {
                IconButton(icon: .replace, label: "Refresh zones", filled: true, action: detector.refreshNow)
                    .disabled(detector.isSearching)
            }
            IconButton(icon: .library, label: "Songs by context", filled: true) { preview = .context(audio.currentContext) }
        }
        .padding(.horizontal, Space.margin)
        .padding(.top, Space.s)
    }

    private var playing: some View {
        HStack(spacing: Space.m) {
            Cover(song: audio.currentSong, size: Size.hit, spinning: !audio.isPaused)
            VStack(alignment: .leading, spacing: 0) {
                Text(audio.currentSong?.title ?? "Nothing playing").type(.label)
                if let song = audio.currentSong {
                    Text(song.artist ?? "Unknown artist").type(.sub).modifier(SubInk())
                }
            }
            .lineLimit(2)
            Spacer(minLength: 0)
            IconButton(icon: audio.isPaused ? .play : .pause, label: audio.isPaused ? "Play" : "Pause", filled: true,
                       action: audio.musicPlayPause)
                .disabled(audio.songQueue.isEmpty)
        }
    }

    private func places(_ ranked: [ContextClassifier.Zone]) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(ranked) { zone in
                Button { preview = .place(zone) } label: {
                    HStack(spacing: Space.m) {
                        ContextBubble(context: zone.context, size: Size.hit)
                        Text(zone.name).type(.label).lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 60)
                }
                .buttonStyle(PlayerButtonStyle())
                .accessibilityLabel("\(zone.name), \(zone.context.displayName)")
                .contextMenu {
                    if !zone.isCustom {
                        Button("Not here", systemImage: "eye.slash") { detector.hide(zone) }
                    }
                }
                .accessibilityActions {
                    if !zone.isCustom { Button("Not here") { detector.hide(zone) } }
                }
            }
        }
    }
}

/// What the detector is doing, in as few lines as it takes.
private struct MapStatus: View {
    let detector: ContextDetector
    let audio: AudioPlayerManager
    let location: LocationHandler
    let detecting: Bool
    @AppStorage(SettingsKey.adaptationEnabled) private var adaptationEnabled = false
    @AppStorage(ContextHold.key) private var contextLocked = false
    @AppStorage(DebugMode.enabledKey) private var debugMode = false
    @AppStorage(DebugMode.contextKey) private var debugContext = ""
    @Environment(\.openURL) private var openURL
    @State private var weatherCredit: WeatherAttribution?

    var body: some View {
        let context = audio.currentContext
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(audio.isLibraryQueue ? audio.playlists.active?.name ?? "Library" : context.displayName).type(.heading)
                .accessibilityAddTraits(.isHeader)
            Text(status).type(.body).accessibilityIdentifier("contextStatus")
            if let music = queueNote(for: context) { Text(music).type(.body) }
            if detecting {
                ForEach(details, id: \.self) { Text($0).type(.sub).modifier(SubInk()) }
            }
            if let weatherCredit, detector.weatherInfluencesMusic { WeatherCredit(attribution: weatherCredit) }
            if let candidate = detector.candidateContext, detecting {
                TextButton(title: "Switch to \(candidate.displayName) now", action: detector.switchNow)
                    .disabled(!detector.canSwitchNow)
                    .padding(.top, Space.s)
            }
            if location.locationMessage != nil,
               adaptationEnabled || location.authorizationStatus == .denied || location.authorizationStatus == .restricted {
                TextButton(title: "Open location settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .padding(.top, Space.s)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: detector.weatherInfluencesMusic) {
            guard detector.weatherInfluencesMusic, weatherCredit == nil else { return }
            weatherCredit = await WeatherKitProvider.attribution()
        }
    }

    private var status: String {
        if detecting { return detector.status }
        if DebugMode.forcedContext(enabled: debugMode, key: debugContext) != nil {
            return "Debug mode. Context chosen in Settings."
        }
        if contextLocked && adaptationEnabled { return "Locked. The music stays as you move." }
        return location.locationMessage ?? "Location is off."
    }

    private func queueNote(for context: MusicContext) -> String? {
        if audio.isKeepingPreviousQueue { return "No songs here, so your last queue keeps playing." }
        if audio.songQueue.isEmpty { return "No songs here, or in All." }
        if !audio.isLibraryQueue && audio.queueSource != context { return "No songs here, so All is playing." }
        return nil
    }

    private var details: [String] {
        var lines: [String] = []
        if DebugMode.showsDetails {
            if let area = detector.geographicContext, area != audio.currentContext { lines.append("Area: \(area.displayName)") }
            if detector.musicReason != "Location" { lines.append("Influence: \(detector.musicReason)") }
            if let distance = detector.boundaryDistance { lines.append("Edge: about \(Int(distance)) m away") }
        }
        if let weather = detector.weatherStatus { lines.append(weather) }
        if let error = detector.searchError { lines.append(error) }
        return lines
    }
}

/// The mark and legal link WeatherKit requires. Nothing shows until the mark has loaded.
private struct WeatherCredit: View {
    let attribution: WeatherAttribution
    @Environment(\.palette) private var palette
    @ScaledMetric(relativeTo: .subheadline) private var height: CGFloat = 14

    var body: some View {
        AsyncImage(url: palette.isDark ? attribution.combinedMarkDarkURL : attribution.combinedMarkLightURL) { phase in
            if let mark = phase.image {
                Link(destination: attribution.legalPageURL) {
                    HStack(spacing: Space.s) {
                        mark.resizable().scaledToFit().frame(height: height)
                        Text("Data sources").type(.sub).modifier(SubInk())
                    }
                    .frame(minHeight: Size.hit)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("\(attribution.serviceName), data sources")
            }
        }
    }
}

/// The one filled button that carries words.
struct TextButton: View {
    let title: String
    let action: () -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        Button(action: action) {
            Text(title).type(.label)
                .foregroundStyle(palette.ground)
                .padding(.horizontal, Space.margin)
                .frame(maxWidth: .infinity, minHeight: Size.hit)
                .background(palette.ink, in: Capsule())
        }
        .buttonStyle(PlayerButtonStyle())
    }
}

private struct ZonesMap: View {
    let detector: ContextDetector
    let places: ArraySlice<ContextClassifier.Zone>
    let onSelect: (ContextClassifier.Zone) -> Void
    @Environment(\.palette) private var palette
    @State private var position: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var camera = CameraTicker()

    var body: some View {
        MapReader { proxy in
            map
                .onMapCameraChange(frequency: .continuous) { _ in camera.tick += 1 }
                .overlay {
                    ZoneGrain(detector: detector, places: places, proxy: proxy, camera: camera)
                        .ignoresSafeArea()
                }
        }
    }

    private var map: some View {
        Map(position: $position) {
            if let snapshot = detector.snapshot {
                ForEach(snapshot.regions) { region in
                    let active = region.context == detector.geographicContext
                    let entering = region.context == detector.candidateContext
                        && region.context != detector.confirmedContext
                    MapPolygon(region.polygon)
                        .foregroundStyle(region.context.palette.ground.opacity(active ? 0.7 : 0.35))
                        .stroke(palette.ink.opacity(entering ? 1 : 0), style: StrokeStyle(lineWidth: 1.5, dash: [5, 5]))
                }
            }
            ForEach(places) { zone in
                Annotation(zone.name, coordinate: zone.coordinate) {
                    Button { onSelect(zone) } label: { ContextBubble(context: zone.context, size: 32) }
                        .buttonStyle(PlayerButtonStyle())
                        .accessibilityLabel("\(zone.name), \(zone.context.displayName)")
                }
            }
            UserAnnotation()
        }
        .safeAreaPadding(.top, Size.hit + Space.l)
        .mapControls { MapUserLocationButton(); MapCompass(); MapScaleView() }
        .accessibilityLabel("Nearby music zones. The filled zone is where you are; a dashed edge is a zone you are entering.")
    }
}

/// Only the grain reads this, so moving the camera never rebuilds the map's content.
@MainActor @Observable
private final class CameraTicker {
    var tick = 0
}

/// MapKit fills polygons with flat colors only, so the dither is drawn above the map
/// and follows its camera.
private struct ZoneGrain: View {
    let detector: ContextDetector
    let places: ArraySlice<ContextClassifier.Zone>
    let proxy: MapProxy
    let camera: CameraTicker
    @Environment(LocationHandler.self) private var location

    var body: some View {
        GeometryReader { geometry in
            let origin = geometry.frame(in: .global).origin
            let _ = camera.tick
            if let snapshot = detector.snapshot {
                let entering = detector.candidateContext == detector.confirmedContext ? nil : detector.candidateContext
                let pins = places.map { (coordinate: $0.coordinate, radius: CGFloat(16)) }
                    + (location.currentLocation.map { [(coordinate: $0.coordinate, radius: CGFloat(12))] } ?? [])
                Canvas { canvas, _ in
                    func place(_ coordinate: CLLocationCoordinate2D) -> CGPoint? {
                        proxy.convert(coordinate, to: .global).map { CGPoint(x: $0.x - origin.x, y: $0.y - origin.y) }
                    }
                    guard let anchor = place(snapshot.projection.coordinate(.init(x: 0, y: 0))) else { return }
                    let regions = Dictionary(uniqueKeysWithValues: snapshot.regions.map { ($0.id, $0.context) })
                    var border = Path()
                    for region in snapshot.geometry.regions {
                        guard let context = regions[region.id] else { continue }
                        var path = Path()
                        for ring in [region.outline] + region.holes {
                            path.addLines(ring.compactMap { place(snapshot.projection.coordinate($0)) })
                            path.closeSubpath()
                        }
                        canvas.fill(path, with: .tiledImage(context.texture.image, origin: anchor),
                                    style: FillStyle(eoFill: true))
                        if context == entering { border.addPath(path) }
                    }
                    canvas.blendMode = .destinationOut
                    canvas.stroke(border, with: .color(.black), lineWidth: 5)
                    for pin in pins {
                        guard let centre = place(pin.coordinate) else { continue }
                        canvas.fill(Path(ellipseIn: CGRect(x: centre.x - pin.radius, y: centre.y - pin.radius,
                                                           width: pin.radius * 2, height: pin.radius * 2)),
                                    with: .color(.black))
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Which songs a place would play. Looking never changes playback.
struct SongPreview: View {
    enum Subject: Identifiable {
        case context(MusicContext)
        case place(ContextClassifier.Zone)

        var id: String {
            switch self {
            case .context(let context): context.storageKey
            case .place(let zone): "place-\(zone.id)"
            }
        }
    }

    @State private var context: MusicContext
    private let place: ContextClassifier.Zone?
    private let onHide: (ContextClassifier.Zone) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelStoreHealth) private var storeHealth
    @Query(sort: \Song.title) private var songs: [Song]

    init(subject: Subject, onHide: @escaping (ContextClassifier.Zone) -> Void) {
        self.onHide = onHide
        switch subject {
        case .context(let context):
            _context = State(initialValue: context)
            place = nil
        case .place(let zone):
            _context = State(initialValue: zone.context)
            place = zone
        }
    }

    var body: some View {
        let songs = AudioPlayerManager.shared.playable(songs)
        let source = PlaybackCoordinator.musicContext(for: context, in: songs)
        let matches = songs.filter { $0.isTagged(source) }
        let usesAll = matches.isEmpty && context != .all
        let shown = usesAll ? songs.filter { $0.isTagged(.all) } : matches
        let palette = context.palette
        VStack(spacing: 0) {
            HStack {
                if let place, !place.isCustom {
                    Button {
                        onHide(place)
                        dismiss()
                    } label: {
                        Text("Not here").type(.label)
                            .padding(.horizontal, Space.gutter)
                    }
                    .buttonStyle(PlayerButtonStyle())
                    .accessibilityHint("Hides this place")
                }
                Spacer()
                IconButton(icon: .close, label: "Close") { dismiss() }
            }
            .padding([.horizontal, .top], Space.gutter)
            ContextIcon(context: context, size: 72).padding(.top, -Space.margin)
            if place == nil { picker }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let place { Text(place.name).type(.heading).accessibilityAddTraits(.isHeader) }
                    if storeHealth.isDegraded {
                        Text("Your library can't be opened.").type(.body)
                    } else if shown.isEmpty {
                        Text(usesAll ? "No songs here, or in All." : "No songs here.").type(.body)
                    } else {
                        if usesAll || source != context {
                            Text("No songs here, so \(usesAll ? "All" : source.displayName) plays.").type(.body)
                        }
                        ForEach(shown) { song in
                            HStack(spacing: Space.m) {
                                Cover(song: song, size: Size.hit)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(song.title).type(.label)
                                    Text(song.artist ?? "Unknown artist").type(.sub).modifier(SubInk())
                                }
                                .lineLimit(2)
                            }
                            .frame(minHeight: 60)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                .padding(Space.margin)
                .frame(maxWidth: Size.content, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .foregroundStyle(palette.ink)
        .background(palette.ground.ignoresSafeArea())
        .tint(palette.ink)
        .environment(\.palette, palette)
        .preferredColorScheme(palette.colorScheme)
        .presentationDetents([.medium, .large])
    }

    private var picker: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Space.s) {
                ForEach(MusicContext.allCases, id: \.self) { choice in
                    Button { context = choice } label: {
                        ContextBubble(context: choice, size: choice == context ? 56 : Size.hit)
                            .frame(width: 56, height: 56)
                    }
                    .buttonStyle(PlayerButtonStyle())
                    .accessibilityLabel(choice.displayName)
                    .accessibilityAddTraits(choice == context ? .isSelected : [])
                }
            }
            .padding(.horizontal, Space.margin)
        }
        .scrollIndicators(.hidden)
        .padding(.top, Space.l)
    }
}
