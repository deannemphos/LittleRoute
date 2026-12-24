import SwiftUI
import MapKit

struct SettingsView: View {
    let contextDetector: ContextDetector
    let locationHandler: LocationHandler

    var body: some View {
        TabView {
            PlaybackSettingsView(contextDetector: contextDetector, locationHandler: locationHandler)
                .tabItem { Label("Settings", systemImage: "gearshape") }
            CustomPlacesView(contextDetector: contextDetector, locationHandler: locationHandler)
                .tabItem { Label("Places", systemImage: "mappin.and.ellipse") }
        }
        .tint(Palette.paper.ink)
        .preferredColorScheme(Palette.paper.colorScheme)
    }
}

private struct PlaybackSettingsView: View {
    let contextDetector: ContextDetector
    let locationHandler: LocationHandler
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(SettingsKey.adaptationEnabled) private var adaptationEnabled = false
    @AppStorage(SettingsKey.backgroundAdaptationEnabled) private var backgroundAdaptationEnabled = false
    @AppStorage(SettingsKey.lowEnergy) private var lowEnergy = false
    @AppStorage(Surface.glassKey) private var liquidGlass = false
    @AppStorage(SettingsKey.zoneDwell) private var dwell = 30.0
    @AppStorage(SettingsKey.musicTransition) private var transition = MusicTransition.fade
    @AppStorage(ContextHold.key) private var contextLocked = false
    @AppStorage(SettingsKey.askedForAlwaysLocation) private var askedForAlways = false
    @Environment(\.openURL) private var openURL
    @AppStorage(Walkthrough.replayKey) private var replaysTips = false
    @AppStorage(DebugMode.enabledKey) private var debugMode = false
    @AppStorage(DebugMode.contextKey) private var debugContext = ""
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    private let graph = AudioGraph.shared
    private let player = AudioPlayerManager.shared

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Liquid Glass", isOn: $liquidGlass)
                        .sensoryFeedback(.selection, trigger: liquidGlass)
                    Menu {
                        ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in
                            Button("\(minutes) minutes") { player.setSleepTimer(minutes: minutes) }
                        }
                        Button("Off") { player.setSleepTimer(minutes: 0) }
                    } label: {
                        LabeledContent("Sleep Timer") {
                            if let end = player.sleepTimerEnd {
                                Text("Pause at \(end, style: .time)")
                            } else {
                                Text("Off")
                            }
                        }
                    }
                    .sensoryFeedback(.selection, trigger: player.sleepTimerEnd)
                }
                .paperRows()
                Section {
                    ForEach(graph.gains.indices, id: \.self) { band in
                        bandRow(band)
                    }
                    Button("Reset Equalizer") { graph.resetGains() }
                        .disabled(graph.gains.allSatisfy { $0 == 0 })
                } header: {
                    Text("Equalizer").font(TypeStyle.label.font)
                } footer: {
                    Text("Applies to everything LittleRoute plays.")
                }
                .paperRows()
                adaptation
                    .paperRows()
                Section {
                    Toggle("Low Energy", isOn: $lowEnergy)
                } footer: {
                    Text(lowPower ? "Low Power Mode is on, so LittleRoute is already saving energy."
                         : "Reduce activity to save battery. This also happens automatically in Low Power Mode.")
                }
                .paperRows()
                Section {
                    Toggle("Show Tips Again", isOn: $replaysTips)
                } footer: {
                    Text("Tips come back after you close LittleRoute and open it again.")
                }
                .paperRows()
                StorageSection()
                    .paperRows()
                #if DEBUG
                debug
                    .paperRows()
                #endif
            }
            .paperForm()
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() } }
            }
        }
    }

    private var adaptation: some View {
        Section {
            Toggle("Adapt Music to Location", isOn: Binding(get: { adaptationEnabled }, set: { enabled in
                if enabled { contextLocked = false }
                else { backgroundAdaptationEnabled = false }
                adaptationEnabled = enabled
            }))
            if adaptationEnabled {
                Toggle("Lock Current Context", isOn: $contextLocked)
                Picker("Confirm New Area", selection: $dwell) {
                    Text("Responsive (15s)").tag(15.0)
                    Text("Stable (30s)").tag(30.0)
                    Text("Conservative (60s)").tag(60.0)
                }
                Picker("Transition", selection: $transition) {
                    ForEach(MusicTransition.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Toggle("Variety", isOn: Binding(get: { contextDetector.varietyEnabled },
                                               set: contextDetector.setVarietyEnabled))
                NavigationLink {
                    ActiveContextsView(contextDetector: contextDetector)
                } label: {
                    LabeledContent("Active Contexts") {
                        let off = contextDetector.switchableContexts.count(where: contextDetector.disabledContexts.contains)
                        Text(off == 0 ? "All" : "\(off) off")
                    }
                }
                .accessibilityIdentifier("activeContexts")
                Toggle("Adapt in Background", isOn: $backgroundAdaptationEnabled)
                    .disabled(locationHandler.authorizationStatus != .authorizedWhenInUse &&
                              locationHandler.authorizationStatus != .authorizedAlways && !backgroundAdaptationEnabled)
                if let settings = URL(string: UIApplication.openSettingsURLString) {
                    if locationHandler.authorizationStatus == .denied || locationHandler.hasReducedAccuracy {
                        Link("Review Location Access", destination: settings)
                    } else if backgroundAdaptationEnabled, locationHandler.authorizationStatus == .authorizedWhenInUse {
                        // iOS shows this prompt only once.
                        Button("Allow Always Access") {
                            if askedForAlways { openURL(settings) } else { locationHandler.requestBackgroundAuthorization() }
                            askedForAlways = true
                        }
                    }
                }
            }
        } header: {
            Text("Automatic Playback").font(TypeStyle.label.font)
        } footer: {
            if !adaptationEnabled {
                Text("Choose music manually, or allow LittleRoute to use your location to match music to nearby places.")
            } else {
                Text("Lock keeps the current music context as you move. Variety favors contexts you hear less often. Adaptation needs Precise Location. In the background it runs while music plays. After a minute paused, open LittleRoute to start it again, or allow Always access.")
            }
        }
    }

    #if DEBUG
    private var debug: some View {
        Section {
            Toggle("Debug Mode", isOn: $debugMode)
            if debugMode {
                Picker("Context", selection: $debugContext) {
                    Text("Automatic").tag("")
                    ForEach(MusicContext.allCases, id: \.self) { Text($0.displayName).tag($0.storageKey) }
                }
            }
        } header: {
            Text("Testing").font(TypeStyle.label.font)
        } footer: {
            Text("Choose a context to switch to it by hand. Location stays paused until you choose Automatic or turn Debug Mode off.")
        }
    }
    #endif

    private func bandRow(_ band: Int) -> some View {
        let frequency = AudioGraph.bandFrequencies[band]
        let name = frequency >= 1_000 ? "\(Int(frequency / 1_000)) kHz" : "\(Int(frequency)) Hz"
        let gain = Int(graph.gains[band])
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
        return layout {
            Text(name).frame(minWidth: 64, alignment: .leading).accessibilityHidden(true)
            Slider(value: Binding(get: { graph.gains[band] }, set: { graph.setGain($0, band: band) }),
                   in: AudioGraph.gainRange, step: 1)
                .accessibilityLabel("\(name) gain")
                .accessibilityValue("\(gain) decibels")
            Text("\(gain > 0 ? "+" : "")\(gain) dB")
                .font(TypeStyle.body.font.monospacedDigit())
                .frame(minWidth: 60, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }
}

private struct ActiveContextsView: View {
    let contextDetector: ContextDetector
    @AppStorage(SettingsKey.contextDisablingAcknowledged) private var disablingAcknowledged = false
    @State private var pendingDisable: MusicContext?

    var body: some View {
        Form {
            Section {
                ForEach(contextDetector.switchableContexts, id: \.self) { context in
                    Toggle(isOn: isEnabled(context)) {
                        Label { Text(context.displayName) } icon: { ContextIcon(context: context, size: 24) }
                    }
                    .accessibilityIdentifier("contextEnabled.\(context.storageKey)")
                }
            } footer: {
                Text("Contexts you turn off are left out of your zones, and the next closest context takes over. Traveling always stays on for when nothing else is nearby.")
            }
            .paperRows()
        }
        .paperForm()
        .navigationTitle("Active Contexts")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: contextDetector.disabledContexts)
        .alert("Turn off this context?", isPresented: Binding(
            get: { pendingDisable != nil }, set: { if !$0 { pendingDisable = nil } }
        ), presenting: pendingDisable) { context in
            Button("Turn Off", role: .destructive) {
                disablingAcknowledged = true
                contextDetector.setContext(context, enabled: false)
            }
            Button("Cancel", role: .cancel) {}
        } message: { context in
            Text("\(context.displayName) will no longer shape your zones or start its music automatically. The next closest context takes over instead. Your songs keep their contexts, and you can turn it back on here at any time.")
        }
    }

    private func isEnabled(_ context: MusicContext) -> Binding<Bool> {
        Binding(get: { !contextDetector.disabledContexts.contains(context) }, set: { enabled in
            if enabled || disablingAcknowledged {
                contextDetector.setContext(context, enabled: enabled)
            } else {
                pendingDisable = context
            }
        })
    }
}

private struct StorageSection: View {
    @State private var summary = "Calculating…"
    @State private var showLibrary = false

    var body: some View {
        Section {
            LabeledContent("Imported Music", value: summary)
            Button("Manage Music") { showLibrary = true }
        } header: {
            Text("Storage").font(TypeStyle.label.font)
        }
        .sheet(isPresented: $showLibrary) { LibraryStack() }
        .task(id: showLibrary || AudioPlayerManager.shared.isImporting) {
            guard !showLibrary, !AudioPlayerManager.shared.isImporting else { return }
            let result = await Self.measureImports()
            if !Task.isCancelled { summary = result }
        }
    }

    nonisolated private static func measureImports() async -> String {
        do {
            let files = try FileManager.default.contentsOfDirectory(
                at: AudioPlayerManager.importedMusicDirectory, includingPropertiesForKeys: [.fileSizeKey],
                options: .skipsHiddenFiles
            ).filter(AudioFile.isSupported)
            guard !files.isEmpty else { return "No imports" }
            let bytes = try files.reduce(Int64(0)) {
                $0 + Int64(try $1.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
            }
            return "\(files.count) • \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))"
        } catch CocoaError.fileReadNoSuchFile {
            return "No imports"
        } catch {
            return "Unavailable"
        }
    }
}

private struct CustomPlacesView: View {
    let contextDetector: ContextDetector
    let locationHandler: LocationHandler
    @Environment(\.dismiss) private var dismiss
    @State private var isAdding = false
    @State private var editing: CustomPlace?
    @State private var pendingDeletion: CustomPlace?

    private func isOff(_ context: MusicContext?) -> Bool {
        context.map(contextDetector.disabledContexts.contains) ?? false
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(contextDetector.customPlaces) { place in
                    let context = MusicContext(storageKey: place.contextKey)
                    Button {
                        editing = place
                    } label: {
                        Label {
                            VStack(alignment: .leading) {
                                Text(place.name)
                                Text("\(context?.displayName ?? place.contextKey), \(Int(place.radius)) m\(isOff(context) ? ", context off" : "")")
                                    .font(TypeStyle.caption.font).foregroundStyle(Palette.paper.sub)
                            }
                        } icon: {
                            if let context { ContextIcon(context: context, size: 24) } else { Image(systemName: "mappin") }
                        }
                    }
                    .accessibilityHint("Edit this place")
                    .swipeActions(allowsFullSwipe: false) {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            pendingDeletion = place
                        }
                    }
                    .paperRows()
                }
                if !contextDetector.hiddenPlaces.isEmpty { hiddenPlaces }
            }
            .paperForm()
            .overlay {
                if contextDetector.customPlaces.isEmpty && contextDetector.hiddenPlaces.isEmpty {
                    ContentUnavailableView("No Custom Places", systemImage: "mappin.slash",
                                           description: Text("Add a place, such as your home or office, and choose the music it should play."))
                }
            }
            .navigationTitle("My Places")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Add Place", systemImage: "plus") { isAdding = true }
                        .accessibilityIdentifier("addCustomPlace")
                }
            }
            .sheet(isPresented: $isAdding) {
                PlaceEditor(original: nil, locationHandler: locationHandler, onSave: contextDetector.addCustomPlace)
            }
            .sheet(item: $editing) { place in
                PlaceEditor(original: place, locationHandler: locationHandler, onSave: contextDetector.updateCustomPlace)
            }
            .alert("Delete this place?", isPresented: Binding(
                get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }
            ), presenting: pendingDeletion) { place in
                Button("Delete", role: .destructive) { contextDetector.removeCustomPlace(id: place.id) }
                Button("Cancel", role: .cancel) {}
            } message: { place in
                Text("“\(place.name)” will be removed from My Places. Your music won’t be deleted.")
            }
            .sensoryFeedback(.success, trigger: contextDetector.customPlaces)
        }
    }

    private var hiddenPlaces: some View {
        Section {
            ForEach(contextDetector.hiddenPlaces) { place in
                LabeledContent {
                    Button("Show again") { contextDetector.unhidePlace(id: place.id) }
                        .buttonStyle(.borderless)
                        .frame(minHeight: Size.hit)
                        .accessibilityLabel("Show again, \(place.name)")
                } label: {
                    Label {
                        Text(place.name)
                    } icon: {
                        if let context = MusicContext(storageKey: place.contextKey) {
                            ContextIcon(context: context, size: 24)
                        } else {
                            Image(systemName: "mappin")
                        }
                    }
                }
            }
        } header: {
            Text("Hidden").font(TypeStyle.label.font)
        }
        .paperRows()
    }
}

private struct PlaceEditor: View {
    let original: CustomPlace?
    let locationHandler: LocationHandler
    let onSave: (CustomPlace) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var context = MusicContext.home
    @State private var radius = CustomPlace.defaultRadius
    @State private var coordinate: CLLocationCoordinate2D?
    @State private var position: MapCameraPosition = .automatic

    private var currentLocation: CLLocationCoordinate2D? { locationHandler.currentLocation?.coordinate }

    private var place: CustomPlace? {
        guard let coordinate,
              var draft = CustomPlace(name: name, latitude: coordinate.latitude, longitude: coordinate.longitude,
                                      contextKey: context.storageKey, radius: radius) else { return nil }
        if let original { draft.id = original.id }
        return draft
    }

    private func centerPin(at point: CLLocationCoordinate2D) {
        coordinate = point
        let span = radius * 4
        position = .region(MKCoordinateRegion(center: point, latitudinalMeters: span, longitudinalMeters: span))
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    TextField("Name", text: $name)
                    Picker("Music", selection: $context) {
                        ForEach(ContextDetector.customPlaceContexts, id: \.self) { context in
                            Text(context.displayName).tag(context)
                        }
                    }
                }
                .paperRows()
                Stepper("Radius: \(Int(radius)) m", value: $radius, in: CustomPlace.radiusRange, step: 25)
                    .paperRows()
                Section {
                    MapReader { proxy in
                        Map(position: $position) {
                            if currentLocation != nil { UserAnnotation() }
                            if let coordinate {
                                Marker(name.isEmpty ? "New place" : name, coordinate: coordinate)
                                MapCircle(center: coordinate, radius: radius)
                                    .foregroundStyle(context.palette.ground.opacity(0.5))
                            }
                        }
                        .onTapGesture { point in
                            if let tapped = proxy.convert(point, from: .local) { coordinate = tapped }
                        }
                    }
                    .frame(height: 260)
                    .listRowInsets(EdgeInsets())
                    .accessibilityLabel("Map. Tap to move the pin.")
                    Button("Use Current Location") {
                        if let currentLocation { centerPin(at: currentLocation) }
                    }
                    .disabled(currentLocation == nil)
                } footer: {
                    Text("Tap the map to move the pin. Music changes after you have been inside the circle for a little while.")
                }
                .paperRows()
            }
            .paperForm()
            .navigationTitle(original == nil ? "Add Place" : "Edit Place")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let place { onSave(place) }
                        dismiss()
                    }
                    .disabled(place == nil)
                }
            }
            .onAppear {
                guard coordinate == nil else { return }
                if let original {
                    name = original.name
                    context = MusicContext(storageKey: original.contextKey) ?? .home
                    radius = original.radius
                    centerPin(at: CLLocationCoordinate2D(latitude: original.latitude, longitude: original.longitude))
                } else if let currentLocation {
                    centerPin(at: currentLocation)
                }
            }
        }
    }
}
