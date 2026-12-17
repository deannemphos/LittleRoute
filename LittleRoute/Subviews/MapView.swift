import SwiftUI
import SwiftData
import MapKit

struct ZonePreview: View {
    let contextDetector: ContextDetector
    var theme: AppTheme = .defaultTheme
    var userLocation: CLLocation?
    var showsIcon = true

    var body: some View {
        let active = contextDetector.geographicContext
        let candidate = contextDetector.candidateContext
        let isRally = theme == .rally
        ZStack {
            theme.labelPaper
            if let snapshot = contextDetector.snapshot, !snapshot.regions.isEmpty {
                let geometry = snapshot.geometry
                let visible = Dictionary(uniqueKeysWithValues: snapshot.regions.map { ($0.id, $0.context) })
                let user = userLocation.map {
                    snapshot.projection.point(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude)
                }
                Canvas { canvas, size in
                    let bounds = geometry.bounds
                    let scale = max(size.width / (bounds.maxX - bounds.minX),
                                    size.height / (bounds.maxY - bounds.minY))
                    let centerX = user?.x ?? (bounds.minX + bounds.maxX) / 2
                    let centerY = user?.y ?? (bounds.minY + bounds.maxY) / 2
                    func project(_ point: ContextZoneGeometry.Point) -> CGPoint {
                        CGPoint(x: size.width / 2 + (point.x - centerX) * scale,
                                y: size.height / 2 - (point.y - centerY) * scale)
                    }
                    for region in geometry.regions {
                        guard let context = visible[region.id] else { continue }
                        var path = Path()
                        for ring in [region.outline] + region.holes {
                            path.addLines(ring.map(project))
                            path.closeSubpath()
                        }
                        let color = context.tint(for: theme)
                        let isActive = context == active
                        let isCandidate = context == candidate
                        canvas.fill(path, with: .color(color.opacity(isActive ? (isRally ? 0.75 : 0.42) : (isRally ? 0.35 : 0.18))),
                                    style: FillStyle(eoFill: true))
                        let outline: Color = isRally ? Rally.printInk.opacity(isActive || isCandidate ? 1 : 0.45) : color
                        canvas.stroke(path, with: .color(outline),
                                      style: StrokeStyle(lineWidth: isActive ? (isRally ? 2.5 : 2) : (isCandidate && isRally ? 1.5 : 1),
                                                         lineJoin: .round,
                                                         dash: isCandidate ? [5, 3] : []))
                    }
                }
            }
            if showsIcon {
                Image(systemName: active?.iconName ?? "map")
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .padding(9)
                    .background(.regularMaterial, in: Circle())
                    .shadow(color: .black.opacity(0.16), radius: 3, y: 1)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct MapView: View {
    let contextDetector: ContextDetector
    let annotations: ArraySlice<ContextClassifier.Zone>
    @State private var position: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var selectedPlace: ContextClassifier.Zone?
    @AppStorage(AppTheme.storageKey) private var themeRaw = AppTheme.defaultTheme.rawValue
    private var theme: AppTheme { AppTheme.current(from: themeRaw) }

    var body: some View {
        Map(position: $position) {
            if let snapshot = contextDetector.snapshot {
                ForEach(snapshot.regions) { region in
                    let active = region.context == contextDetector.geographicContext
                    let pending = region.context == contextDetector.candidateContext &&
                        region.context != contextDetector.confirmedContext
                    let tint = region.context.tint(for: theme)
                    MapPolygon(region.polygon)
                        .foregroundStyle(tint.opacity(active ? (theme == .rally ? 0.4 : 0.25) : (theme == .rally ? 0.16 : 0.09)))
                        .stroke(tint.opacity(active || pending ? 0.95 : 0.5),
                                style: StrokeStyle(lineWidth: active ? 3 : (pending ? 2 : 1),
                                                   dash: pending ? [6, 4] : []))
                }
            }
            ForEach(annotations) { zone in
                Annotation(zone.name, coordinate: zone.coordinate) {
                    Button { selectedPlace = zone } label: {
                        annotationBadge(zone.context)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("\(zone.name), \(zone.context.tagName)")
                }
            }
            UserAnnotation()
        }
        .mapControls { MapUserLocationButton(); MapCompass(); MapScaleView() }
        .accessibilityLabel("Nearby music zones. Solid outline marks your area; dashed outline marks a candidate.")
        .sheet(item: $selectedPlace) { zone in
            ContextSongPreview(context: zone.context, place: zone.name)
        }
    }

    @ViewBuilder
    private func annotationBadge(_ context: MusicContext) -> some View {
        let glyph = Image(systemName: context.iconName).font(.caption.bold()).padding(6)
        if theme == .rally {
            glyph
                .foregroundStyle(context.rallyTintText)
                .background(Circle().fill(context.rallyTint))
                .overlay(Circle().strokeBorder(Rally.printInk, lineWidth: 2))
                .background(Circle().fill(Rally.marigold).offset(x: 1.5, y: 2))
        } else {
            glyph
                .foregroundStyle(.primary)
                .background(.regularMaterial, in: Circle())
                .overlay(Circle().strokeBorder(context.tintColor, lineWidth: 2))
        }
    }
}

private struct ContextSongPreview: View {
    @State var context: MusicContext
    var place: String? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelStoreHealth) private var storeHealth
    @Query(sort: \Song.title) private var songs: [Song]
    @AppStorage(AppTheme.storageKey) private var themeRaw = AppTheme.defaultTheme.rawValue
    private var theme: AppTheme { AppTheme.current(from: themeRaw) }

    var body: some View {
        let matches = songs.filter { $0.isTagged(context) }
        let useFallback = matches.isEmpty && context != .all
        let preview = useFallback ? songs.filter { $0.isTagged(.all) } : matches
        NavigationStack {
            List {
                Section {
                    if let place {
                        Label(place, systemImage: context.iconName)
                        LabeledContent("Context", value: context.tagName)
                    } else {
                        Picker("Context", selection: $context) {
                            ForEach(MusicContext.allCases, id: \.self) { choice in
                                Label(choice.tagName, systemImage: choice.iconName).tag(choice)
                            }
                        }
                        .sensoryFeedback(.selection, trigger: context)
                    }
                } footer: {
                    if place != nil {
                        Text("Outlines show listening areas, not property boundaries.")
                    }
                    Text("Previewing songs won’t change playback.")
                }
                .rallyRows(theme)
                if storeHealth.isDegraded {
                    Text("Your music library is unavailable.")
                } else if preview.isEmpty {
                    Text(useFallback ? "No songs tagged \(context.displayName) or Fallback." : "No songs tagged Fallback.")
                } else {
                    Section {
                        ForEach(preview) { song in
                            VStack(alignment: .leading) {
                                Text(song.title)
                                if let artist = song.artist { Text(artist).font(.subheadline).foregroundStyle(.secondary) }
                            }
                        }
                    } header: {
                        RallyDecalHeader(useFallback ? "Fallback · No songs tagged \(context.displayName)" : "Matching songs",
                                         theme: theme)
                    }
                    .rallyRows(theme)
                }
            }
            .rallyForm(theme)
            .navigationTitle("Song Preview").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }
}

struct ContextStatusView: View {
    let contextDetector: ContextDetector
    let audioManager: AudioPlayerManager
    @AppStorage(AppTheme.storageKey) private var themeRaw = AppTheme.defaultTheme.rawValue
    private var theme: AppTheme { AppTheme.current(from: themeRaw) }

    var body: some View {
        let music = audioManager.currentContext
        VStack(alignment: .leading, spacing: 12) {
            Label(audioManager.isLibraryQueue ? "Music: Library" : "Music: \(music.tagName)",
                  systemImage: audioManager.isLibraryQueue ? "music.note.list" : music.iconName)
                .font(.headline)
            Text(contextDetector.status)
                .accessibilityIdentifier("contextStatus")
            if audioManager.isKeepingPreviousQueue {
                Text("No songs match \(music.tagName), so we kept your previous queue.")
            } else if audioManager.songQueue.isEmpty {
                Text(music == .all
                     ? "Import songs to start listening."
                     : "No songs tagged \(music.displayName) or Fallback. Import music or edit tags in your library.")
            } else if !audioManager.isLibraryQueue && audioManager.queueSource != music {
                Text("Using songs tagged Fallback because none are tagged \(music.displayName).")
            }
            VStack(alignment: .leading, spacing: 6) {
                if let area = contextDetector.geographicContext {
                    LabeledContent("Area", value: area.displayName)
                }
                if contextDetector.musicReason != "Location" {
                    LabeledContent("Influence", value: contextDetector.musicReason)
                }
                if let distance = contextDetector.boundaryDistance {
                    LabeledContent("Nearest boundary") {
                        Text("About \(distance, format: .number.precision(.fractionLength(0))) m")
                    }
                }
                if let weather = contextDetector.weatherStatus { Text(weather) }
            }
            .font(.subheadline)
            if let error = contextDetector.searchError { Label(error, systemImage: "exclamationmark.triangle") }
            if let candidate = contextDetector.candidateContext {
                Button { contextDetector.switchNow() } label: {
                    Text("Switch Now to \(candidate.displayName)").frame(maxWidth: .infinity, minHeight: 44)
                }
                .modifier(ProminentActionStyle(theme: theme))
                .disabled(!contextDetector.canSwitchNow)
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ExpandedContextMap: View {
    let contextDetector: ContextDetector
    let audioManager: AudioPlayerManager
    @Environment(\.dismiss) private var dismiss
    @Environment(LocationHandler.self) private var location
    @Environment(\.modelStoreHealth) private var storeHealth
    @AppStorage("adaptationEnabled") private var adaptationEnabled = false
    @AppStorage("contextLocked") private var contextLocked = false
    @State private var showNearby = false
    @State private var showPreview = false
    @State private var selectedPlace: ContextClassifier.Zone?
    @AppStorage(AppTheme.storageKey) private var themeRaw = AppTheme.defaultTheme.rawValue
    private var theme: AppTheme { AppTheme.current(from: themeRaw) }

    private var detecting: Bool {
        PlaybackCoordinator.isTesting || (audioManager.hasLibrarySongs && !storeHealth.isDegraded &&
            AdaptationPolicy(enabled: adaptationEnabled, locked: contextLocked,
                             authorization: location.authorizationStatus,
                             precise: !location.hasReducedAccuracy).mode(playing: false) != .off)
    }

    var body: some View {
        let ranked = contextDetector.zones.sorted { $0.score > $1.score }
        NavigationStack {
            VStack(spacing: 0) {
                if detecting {
                    MapView(contextDetector: contextDetector, annotations: ranked.prefix(8))
                        .accessibilityIdentifier("expandedContextMap")
                } else {
                    ContentUnavailableView("Live zones paused", systemImage: "map",
                        description: Text("Preview music for any context without sharing your location."))
                }
                Button { showPreview = true } label: {
                    Label(theme == .rally ? "PREVIEW SONGS" : "Preview Songs", systemImage: "music.note.list")
                        .frame(maxWidth: .infinity, minHeight: theme == .rally ? 28 : 44)
                }
                .modifier(SecondaryActionStyle(theme: theme))
                .accessibilityLabel("Preview Songs")
                .padding(.horizontal)
                .padding(.top, theme == .rally ? 10 : 0)
                .sheet(isPresented: $showPreview) {
                    ContextSongPreview(context: audioManager.currentContext)
                }
                ScrollView {
                    if detecting {
                        ContextStatusView(contextDetector: contextDetector, audioManager: audioManager)
                        if theme == .rally { ZoneLegend() }
                        Text("Solid: your area. Dashed: entering. Crossing starts confirmation, not an immediate switch. Unshaded ground outside loaded zones is unknown.")
                            .font(.caption).padding(.vertical, 8)
                        DisclosureGroup("Nearby places", isExpanded: $showNearby) {
                            ForEach(ranked) { zone in
                                Button { selectedPlace = zone } label: {
                                    if theme == .rally {
                                        PlaceChip(name: zone.name, context: zone.context)
                                    } else {
                                        Label("\(zone.name) - \(zone.context.tagName)", systemImage: zone.context.iconName)
                                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    }
                                }
                                .accessibilityLabel("\(zone.name) - \(zone.context.tagName)")
                            }
                        }
                        .sheet(item: $selectedPlace) { zone in
                            ContextSongPreview(context: zone.context, place: zone.name)
                        }
                    }
                    HStack {
                        Text(audioManager.currentSong?.title ?? "No song playing").lineLimit(2)
                        Spacer()
                        Button { audioManager.musicPlayPause() } label: {
                            Image(systemName: audioManager.isPaused ? "play.fill" : "pause.fill")
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityLabel(audioManager.isPaused ? "Play" : "Pause")
                        .disabled(audioManager.songQueue.isEmpty)
                    }
                }
                .padding().frame(maxHeight: 240)
            }
            .background { if theme == .rally { RallyPaper() } }
            .foregroundStyle(theme == .rally ? AnyShapeStyle(Rally.ink) : AnyShapeStyle(.foreground))
            .tint(theme == .rally ? Rally.accentText : nil)
            .navigationTitle("Music Zones").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() } }
                if detecting {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Refresh") { contextDetector.refreshNow() }.disabled(contextDetector.isSearching)
                    }
                }
            }
        }
    }
}

private struct ProminentActionStyle: ViewModifier {
    let theme: AppTheme

    func body(content: Content) -> some View {
        if theme == .rally {
            content.buttonStyle(RallyPillButtonStyle(isActive: true))
        } else {
            content.buttonStyle(.borderedProminent)
        }
    }
}

private struct SecondaryActionStyle: ViewModifier {
    let theme: AppTheme

    func body(content: Content) -> some View {
        if theme == .rally {
            content.buttonStyle(RallyPillButtonStyle())
        } else {
            content.buttonStyle(.bordered)
        }
    }
}

private struct ZoneLegend: View {
    var body: some View {
        HStack(spacing: 14) {
            key("YOUR AREA", dash: [])
            key("ENTERING", dash: [5, 3])
        }
        .themedFont(.chipLabel, theme: .rally)
        .foregroundStyle(Rally.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)
        .accessibilityHidden(true)
    }

    private func key(_ title: String, dash: [CGFloat]) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 3)
                .fill(Rally.kelly.opacity(0.4))
                .overlay(RoundedRectangle(cornerRadius: 3)
                    .stroke(Rally.ink, style: StrokeStyle(lineWidth: dash.isEmpty ? 2.5 : 1.5, dash: dash)))
                .frame(width: 26, height: 16)
            Text(title)
        }
    }
}

private struct PlaceChip: View {
    let name: String
    let context: MusicContext

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: context.iconName)
                .font(.caption.bold())
                .foregroundStyle(context.rallyTintText)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 6).fill(context.rallyTint))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Rally.printInk, lineWidth: 2))
            VStack(alignment: .leading, spacing: 0) {
                Text(name).foregroundStyle(Rally.ink)
                Text(context.tagName.uppercased())
                    .themedFont(.chipLabel, theme: .rally)
                    .foregroundStyle(Rally.inkSoft)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }
}
