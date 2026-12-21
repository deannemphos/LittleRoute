import SwiftUI
import SwiftData
import MapKit

struct ZonePreview: View {
    let contextDetector: ContextDetector
    var userLocation: CLLocation?
    var showsIcon = true

    var body: some View {
        let active = contextDetector.geographicContext
        let candidate = contextDetector.candidateContext
        ZStack {
            Color.white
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
                        let color = context.tintColor
                        let isActive = context == active
                        let isCandidate = context == candidate
                        canvas.fill(path, with: .color(color.opacity(isActive ? 0.75 : 0.35)),
                                    style: FillStyle(eoFill: true))
                        let outline = Color.black.opacity(isActive || isCandidate ? 1 : 0.45)
                        canvas.stroke(path, with: .color(outline),
                                      style: StrokeStyle(lineWidth: isActive ? 2.5 : (isCandidate ? 1.5 : 1),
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

    var body: some View {
        Map(position: $position) {
            if let snapshot = contextDetector.snapshot {
                ForEach(snapshot.regions) { region in
                    let active = region.context == contextDetector.geographicContext
                    let pending = region.context == contextDetector.candidateContext &&
                        region.context != contextDetector.confirmedContext
                    let tint = region.context.tintColor
                    MapPolygon(region.polygon)
                        .foregroundStyle(tint.opacity(active ? 0.4 : 0.16))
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
        Image(systemName: context.iconName).font(.caption.bold()).padding(6)
            .foregroundStyle(.primary)
            .background(.regularMaterial, in: Circle())
            .overlay(Circle().strokeBorder(context.tintColor, lineWidth: 2))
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
                .paperRows(theme)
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
                        Text(useFallback ? "Fallback · No songs tagged \(context.displayName)" : "Matching songs").font(.headline)
                    }
                    .paperRows(theme)
                }
            }
            .paperForm(theme)
            .navigationTitle("Song Preview").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }
}

struct ContextStatusView: View {
    let contextDetector: ContextDetector
    let audioManager: AudioPlayerManager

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
                .buttonStyle(.borderedProminent)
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
    @State private var playTap = 0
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
                    Label { Text("Preview Songs") } icon: { RouteIcon(.queue, size: 18) }
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Preview Songs")
                .sensoryFeedback(.selection, trigger: showPreview) { _, opening in opening }
                .padding(.horizontal)
                .padding(.top, 10)
                .sheet(isPresented: $showPreview) {
                    ContextSongPreview(context: audioManager.currentContext)
                }
                ScrollView {
                    if detecting {
                        ContextStatusView(contextDetector: contextDetector, audioManager: audioManager)
                        ZoneLegend()
                        Text("Solid: your area. Dashed: entering. Crossing starts confirmation, not an immediate switch. Unshaded ground outside loaded zones is unknown.")
                            .font(.caption).padding(.vertical, 8)
                        DisclosureGroup("Nearby places", isExpanded: $showNearby) {
                            ForEach(ranked) { zone in
                                Button { selectedPlace = zone } label: {
                                    PlaceChip(name: zone.name, context: zone.context)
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
                        Button { playTap += 1; audioManager.musicPlayPause() } label: {
                            RouteIcon(audioManager.isPaused ? .play : .pause)
                        }
                        .buttonStyle(PlayerButtonStyle())
                        .sensoryFeedback(.impact(weight: .light), trigger: playTap)
                        .accessibilityLabel(audioManager.isPaused ? "Play" : "Pause")
                        .disabled(audioManager.songQueue.isEmpty)
                    }
                }
                .padding().frame(maxHeight: 240)
            }
            .background(theme.paperColor.ignoresSafeArea())
            .tint(.black)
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

private struct ZoneLegend: View {
    var body: some View {
        HStack(spacing: 14) {
            key("YOUR AREA", dash: [])
            key("ENTERING", dash: [5, 3])
        }
        .font(.caption.bold())
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)
        .accessibilityHidden(true)
    }

    private func key(_ title: String, dash: [CGFloat]) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 3)
                .fill(Color.white.opacity(0.4))
                .overlay(RoundedRectangle(cornerRadius: 3)
                    .stroke(Color.black, style: StrokeStyle(lineWidth: dash.isEmpty ? 2.5 : 1.5, dash: dash)))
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
                .foregroundStyle(.black)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 6).fill(context.tintColor))
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(.headline)
                Text(context.tagName.uppercased())
                    .font(.caption.bold())
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }
}
