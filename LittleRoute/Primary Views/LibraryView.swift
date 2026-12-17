//
//  LibraryView.swift
//  LittleRoute
//
//  Viewer for user-imported songs (Documents/Music). Lets the user
//  import new MP3s and tag each song with the contexts it should play in.
//

import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct LibraryView: View {
    @State private var sortByArtist = false

    var body: some View {
        LibraryContent(sortByArtist: $sortByArtist)
    }
}

private struct LibrarySearch: ViewModifier {
    @Binding var query: String
    @State private var input = ""

    func body(content: Content) -> some View {
        content
            .searchable(text: $input, prompt: "Title, artist or filename")
            .task(id: input) {
                if !input.isEmpty {
                    do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
                }
                query = input
            }
            .onChange(of: query) { _, text in
                if text.isEmpty { input = "" }
            }
    }
}

private struct LibraryContent: View {
    private let audioManager = AudioPlayerManager.shared
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelStoreHealth) private var storeHealth
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("contextLocked") private var contextLocked = false

    @Query private var songs: [Song]
    @Binding var sortByArtist: Bool
    @State private var showFileImporter = false
    @State private var searchText = ""
    @State private var filter: MusicContext?
    private enum CollectionFilter: String, CaseIterable {
        case all = "All", favorites = "Favorites", recent = "Recent"
    }
    @State private var collection = CollectionFilter.all
    @State private var replacingExisting = false
    @State private var pendingDeletion: Song?
    @State private var expandedSongs: Set<PersistentIdentifier> = []
    @State private var selecting = false
    @State private var selection: Set<PersistentIdentifier> = []
    @State private var showTags = false
    @State private var showReport = false
    @State private var playbackFeedback = false

    @AppStorage(AppTheme.storageKey) private var themeRaw = AppTheme.defaultTheme.rawValue
    private var theme: AppTheme { AppTheme.current(from: themeRaw) }

    init(sortByArtist: Binding<Bool>) {
        _sortByArtist = sortByArtist
        let title = SortDescriptor(\Song.title, comparator: .localizedStandard)
        let artist = SortDescriptor(\Song.artist, comparator: .localizedStandard)
        let order = sortByArtist.wrappedValue ? [artist, title] : [title, artist]
        _songs = Query(sort: order + [SortDescriptor(\Song.songName)])
    }

    private func matches(_ song: Song) -> Bool {
        if let filter, !song.isTagged(filter) { return false }
        return searchText.isEmpty || song.title.localizedStandardContains(searchText)
            || (song.artist ?? "").localizedStandardContains(searchText)
            || song.songName.localizedStandardContains(searchText)
    }

    private func visibleSongs(_ imported: [Song]) -> [Song] {
        switch collection {
        case .all: return filter == nil && searchText.isEmpty ? imported : imported.filter(matches)
        case .favorites:
            return imported.filter { audioManager.history.favorites.contains($0.listeningID) && matches($0) }
        case .recent:
            let recent = Set(audioManager.history.plays)
            var byID = Dictionary(imported.filter { recent.contains($0.listeningID) && matches($0) }
                .map { ($0.listeningID, $0) }, uniquingKeysWith: { first, _ in first })
            return audioManager.history.plays.compactMap { byID.removeValue(forKey: $0) }
        }
    }

    var body: some View {
        let imported = songs.filter(\.isImported)
        let visible = visibleSongs(imported)
        NavigationStack {
            ZStack {
                if theme == .rally {
                    RallyPaper()
                } else {
                    Color.clear
                        .background(theme.background)
                        .ignoresSafeArea()
                }

                if storeHealth.isDegraded {
                    ContentUnavailableView(
                        "Library Unavailable",
                        systemImage: "externaldrive.badge.exclamationmark",
                        description: Text("Your saved library could not be opened. Importing and editing are disabled to prevent unsaved changes. Your library has not been deleted. Close and reopen LittleRoute to retry.")
                    )
                    .accessibilityIdentifier("libraryUnavailable")
                } else if imported.isEmpty {
                    ContentUnavailableView {
                        Label("No imported songs yet", systemImage: "music.note.house")
                    } description: {
                        Text("Add MP3s from Files, then tag where they should play.")
                    } actions: {
                        Button("Import MP3s") { beginImport() }
                            .modifier(ProminentButton(theme: theme))
                            .disabled(audioManager.isImporting)
                    }
                } else if visible.isEmpty {
                    ContentUnavailableView {
                        Label("No matching songs", systemImage: "magnifyingglass")
                    } description: {
                        Text("Try another collection, title, artist, filename or context.")
                    } actions: {
                        Button("Clear Search and Filter") { searchText = ""; filter = nil; collection = .all }
                    }
                } else {
                    List {
                        ForEach(visible, id: \.persistentModelID) { song in
                            songCard(song)
                                .listRowSeparator(.hidden)
                                .listRowBackground(Color.clear)
                                .listRowInsets(EdgeInsets(top: 7, leading: 16, bottom: 7, trailing: 16))
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button(role: .destructive) {
                                        pendingDeletion = song
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                    .disabled(audioManager.isImporting || selecting)
                                }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle("My Music")
            .navigationBarTitleDisplayMode(.inline)
            .tint(theme == .rally ? Rally.accentText : nil)
            .foregroundStyle(theme == .rally ? AnyShapeStyle(Rally.ink) : AnyShapeStyle(.foreground))
            .sensoryFeedback(.selection, trigger: selection)
            .sensoryFeedback(.selection, trigger: playbackFeedback)
            .modifier(LibrarySearch(query: $searchText))
            .safeAreaInset(edge: .top) {
                if !storeHealth.isDegraded && !imported.isEmpty && !selecting {
                    collectionPicker
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !storeHealth.isDegraded { importStatus(imported) }
            }
            .sheet(isPresented: $showTags) {
                let targets = imported.filter { selection.contains($0.persistentModelID) }
                NavigationStack {
                    ScrollView {
                        TagEditor(targets: targets, library: songs, theme: theme).padding()
                    }
                    .navigationTitle("Tag \(targets.count) selected")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        Button("Done") { showTags = false }
                    }
                }
            }
            .sheet(isPresented: $showReport) {
                NavigationStack {
                    ScrollView {
                        Text(audioManager.importReport ?? "").textSelection(.enabled).padding()
                    }
                    .navigationTitle("Library Report")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Done") { showReport = false } }
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(selecting ? "Cancel" : "Select") {
                        selecting.toggle()
                        selection.removeAll()
                    }
                    .disabled(storeHealth.isDegraded || imported.isEmpty || audioManager.isImporting)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Import MP3s") { beginImport() }
                        Button("Replace Matching Imports") { beginImport(replace: true) }
                    } label: {
                        Label("Import", systemImage: "plus")
                    }
                    .disabled(storeHealth.isDegraded || audioManager.isImporting || selecting)
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    if selecting {
                        Button("Select Results") {
                            selection.formUnion(visible.map(\.persistentModelID))
                        }
                        .disabled(visible.isEmpty)
                        Spacer()
                        Button("Tag Selected (\(selection.count))") { showTags = true }
                            .disabled(selection.isEmpty)
                    } else if !storeHealth.isDegraded && !imported.isEmpty {
                        Picker("Sort songs", selection: $sortByArtist) {
                            Text("Title").tag(false)
                            Text("Artist").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .disabled(collection == .recent)
                        Spacer()
                        Menu {
                            Picker("Filter by context", selection: $filter) {
                                Text("All contexts").tag(nil as MusicContext?)
                                ForEach(MusicContext.allCases, id: \.self) { context in
                                    Text(context.tagName).tag(Optional(context))
                                }
                            }
                        } label: {
                            Label(filter?.tagName ?? "All contexts",
                                  systemImage: filter == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                                .labelStyle(.titleAndIcon)
                        }
                    }
                }
            }
            .confirmationDialog("Delete imported song?", isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ), titleVisibility: .visible, presenting: pendingDeletion) { song in
                Button("Delete Song", role: .destructive) {
                    deleteSong(song)
                    pendingDeletion = nil
                }
                Button("Cancel", role: .cancel) { pendingDeletion = nil }
            } message: { song in
                Text("Remove “\(song.title)” and its imported audio? Keep your original file to import it again. A bundled copy, if present, will be kept.")
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.mp3],
                allowsMultipleSelection: true
            ) { result in
                switch result {
                case .success(let urls):
                    guard !storeHealth.isDegraded else { return }
                    let replace = replacingExisting
                    Task {
                        await audioManager.importSongs(from: urls, modelContext: modelContext,
                                                       replacingExisting: replace)
                    }
                case .failure(let error):
                    audioManager.importReport = "Could not open the selected files: \(error.localizedDescription). Choose Import to retry."
                }
            }
        }
    }

    private var collectionPicker: some View {
        VStack {
            Picker("Collection", selection: $collection) {
                ForEach(CollectionFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            if collection == .recent {
                let plays = audioManager.history.plays
                DisclosureGroup("Listening summary") {
                    Text("Last \(plays.count) plays · \(Set(plays).count) different songs. Up to \(ListeningHistory.limit) plays saved on this device.")
                        .font(.footnote)
                    Button("Clear History", role: .destructive) { audioManager.history.clearPlays() }
                        .disabled(plays.isEmpty)
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, theme == .rally ? 6 : 0)
        .background { barBackground }
    }

    @ViewBuilder
    private var barBackground: some View {
        if theme == .rally {
            Rally.card
                .overlay(alignment: .bottom) { Rectangle().fill(Rally.ink).frame(height: 2) }
                .ignoresSafeArea(edges: .horizontal)
        } else {
            Rectangle().fill(.regularMaterial)
        }
    }

    private func beginImport(replace: Bool = false) {
        replacingExisting = replace
        showFileImporter = true
    }

    @ViewBuilder
    private func importStatus(_ imported: [Song]) -> some View {
        if audioManager.isImporting {
            HStack {
                ProgressView("Importing music", value: audioManager.importProgress)
                Button("Cancel") { audioManager.cancelImport() }.frame(minHeight: 44)
            }
            .padding(.horizontal)
            .background { barBackground }
        } else if let report = audioManager.importReport {
            HStack {
                Button {
                    showReport = true
                } label: {
                    Text(report).font(.footnote).lineLimit(2)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .accessibilityHint("Shows the full report.")
                .accessibilityIdentifier("importReport")
                if !audioManager.lastImportedNames.isEmpty && !selecting {
                    Button("Tag Last Import") {
                        selection = Set(imported.filter {
                            audioManager.lastImportedNames.contains($0.songName)
                        }.map(\.persistentModelID))
                        showTags = !selection.isEmpty
                    }
                    .frame(minHeight: 44)
                }
                Button {
                    audioManager.importReport = nil
                } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Dismiss Report")
            }
            .padding(.horizontal)
            .background { barBackground }
        }
    }

    private func songCard(_ song: Song) -> some View {
        let id = song.persistentModelID
        let isExpanded = expandedSongs.contains(id)
        let isSelected = selection.contains(id)
        return VStack(alignment: .leading, spacing: 10) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 4))
            layout {
                songDetails(song, selected: isSelected)
                if !selecting {
                    HStack(spacing: 4) {
                        Button {
                            withAnimation(reduceMotion ? nil : .snappy) {
                                expandedSongs.formSymmetricDifference([id])
                            }
                        } label: {
                            Image(systemName: isExpanded ? "tag.fill" : "tag").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Tags for \(song.title)")
                        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
                        let favorite = audioManager.history.favorites.contains(song.listeningID)
                        Button {
                            audioManager.history.toggleFavorite(song.listeningID)
                        } label: {
                            Image(systemName: favorite ? "heart.fill" : "heart").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(favorite ? "Remove \(song.title) from favorites" : "Add \(song.title) to favorites")
                        .sensoryFeedback(.selection, trigger: favorite)
                        Button {
                            contextLocked = true
                            audioManager.playNext(song)
                            playbackFeedback.toggle()
                        } label: {
                            Image(systemName: "text.line.first.and.arrowtriangle.forward")
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Play \(song.title) next")
                        .disabled(audioManager.currentSong?.songName == song.songName)
                    }
                }
            }
            .buttonStyle(.borderless)
            .disabled(storeHealth.isDegraded || audioManager.isImporting)
            .sensoryFeedback(.selection, trigger: isExpanded)

            if isExpanded && !selecting {
                Text("Imported audio: \(song.songName).mp3")
                    .font(.caption)
                    .foregroundStyle(cardSubtitleColor)
                TagEditor(targets: [song], library: songs, theme: theme)
            }
        }
        .padding(12)
        .modifier(SongCardBackground(theme: theme))
    }

    private func songDetails(_ song: Song, selected: Bool) -> some View {
        Button {
            if selecting {
                selection.formSymmetricDifference([song.persistentModelID])
            } else {
                contextLocked = true
                audioManager.playFromLibrary(song, songs: songs)
                playbackFeedback.toggle()
            }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title)
                        .themedFont(.cardTitle, theme: theme)
                        .foregroundStyle(cardTitleColor)
                    Text(song.artist ?? "Unknown Artist")
                        .themedFont(.cardSubtitle, theme: theme)
                        .foregroundStyle(cardSubtitleColor)
                    if song.taggedContexts.isEmpty {
                        Label("No tags · manual play only", systemImage: "exclamationmark.triangle")
                            .font(.caption)
                    }
                }
                Spacer()
                if selecting {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(selecting ? (selected ? "Selected" : "Not selected") : "")
        .accessibilityHint(selecting ? "Toggles selection." : "Plays this song and locks the queue.")
    }

    private var cardTitleColor: Color {
        switch theme {
        case .rally: Rally.ink
        case .y2k: Y2K.chromeDark
        case .minimal, .sapphire: .primary
        }
    }

    private var cardSubtitleColor: Color {
        switch theme {
        case .rally: Rally.inkSoft
        case .y2k: Y2K.chromeDark.opacity(0.7)
        case .minimal, .sapphire: .secondary
        }
    }

    private func deleteSong(_ song: Song) {
        guard !storeHealth.isDegraded, !audioManager.isImporting else { return }
        let identifier = song.persistentModelID
        if audioManager.deleteImportedSong(song, modelContext: modelContext) {
            expandedSongs.remove(identifier)
        }
    }
}

private struct TagEditor: View {
    let targets: [Song]
    let library: [Song]
    let theme: AppTheme
    private let audioManager = AudioPlayerManager.shared
    @Environment(\.modelContext) private var modelContext
    @Environment(\.modelStoreHealth) private var storeHealth
    @State private var pendingRemoval: MusicContext?
    @State private var saveError: String?
    @ScaledMetric(relativeTo: .caption) private var chipMinWidth: CGFloat = 114

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if targets.count > 1 {
                Text("✓ applies to all selected songs. Tap a partial tag (−) to add it to all, or a checked tag to remove it from all.")
                    .font(.footnote)
            }
            tagGroup("Automatic places", [.beach, .gym, .restaurant, .store, .park, .city])
            tagGroup("Weather and travel", [.rainy, .snowy, .traveling])
            tagGroup("Custom places and manual tags", [.home, .work, .street, .mountain, .town, .water, .driving])
            tagGroup("When no songs match the current context", [.all])
        }
        .disabled(targets.isEmpty || storeHealth.isDegraded || audioManager.isImporting)
        .confirmationDialog("Remove the last tag?", isPresented: Binding(
            get: { pendingRemoval != nil },
            set: { if !$0 { pendingRemoval = nil } }
        ), titleVisibility: .visible, presenting: pendingRemoval) { context in
            Button("Remove \(context.tagName)", role: .destructive) { save(context, tagged: false) }
        } message: { _ in
            Text("Songs without tags won’t play automatically. You can still play them from My Music.")
        }
        .alert("Could not save tags", isPresented: Binding(
            get: { saveError != nil },
            set: { if !$0 { saveError = nil } }
        )) { Button("OK") {} } message: { Text(saveError ?? "") }
    }

    private func tagGroup(_ label: String, _ contexts: [MusicContext]) -> some View {
        VStack(alignment: .leading) {
            RallyDecalHeader(label, theme: theme)
                .font(theme == .rally ? nil : .subheadline.bold())
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: chipMinWidth), spacing: 8)], spacing: 8) {
                ForEach(contexts, id: \.self) { context in
                    contextChip(context)
                }
            }
        }
    }

    private func contextChip(_ context: MusicContext) -> some View {
        let count = targets.count { $0.isTagged(context) }
        let isTagged = count == targets.count
        return Button {
            if isTagged && targets.contains(where: { $0.taggedContexts.allSatisfy { $0 == context } }) {
                pendingRemoval = context
            } else {
                save(context, tagged: !isTagged)
            }
        } label: {
            HStack(spacing: 4) {
                if count > 0 {
                    Image(systemName: isTagged ? "checkmark" : "minus").accessibilityHidden(true)
                }
                Text(theme == .rally ? context.tagName.uppercased() : context.tagName)
            }
            .themedFont(.chipLabel, theme: theme)
            .lineLimit(2)
            .minimumScaleFactor(0.75)
            .modifier(ChipStyle(theme: theme, context: context, isTagged: isTagged))
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: count)
        .accessibilityLabel(context.tagName)
        .accessibilityValue(isTagged ? "On" : (count == 0 ? "Off" : "Partially selected"))
        .accessibilityHint(isTagged ? "Removes this tag." : "Adds this tag.")
    }

    private func save(_ context: MusicContext, tagged: Bool) {
        guard !storeHealth.isDegraded, !audioManager.isImporting else { return }
        let previousTags = targets.map(\.locations)
        for song in targets { song.setTagged(context, tagged) }
        do {
            try modelContext.save()
            audioManager.reloadQueue(newContext: audioManager.currentContext,
                                     shuffle: audioManager.isShuffled, songs: library)
        } catch {
            for (song, tags) in zip(targets, previousTags) { song.locations = tags }
            saveError = "\(error.localizedDescription) Your previous tags were restored. Try again."
        }
    }
}

private struct SongCardBackground: ViewModifier {
    let theme: AppTheme

    func body(content: Content) -> some View {
        switch theme {
        case .rally:
            content.rallyMisprint(RoundedRectangle(cornerRadius: 14), fill: Rally.card)
        case .y2k, .minimal, .sapphire:
            content
                .background(
                    RoundedRectangle(cornerRadius: 16)
                        .fill(theme == .y2k ? AnyShapeStyle(Color.white.opacity(0.55)) : AnyShapeStyle(Color(.secondarySystemBackground)))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(theme == .y2k ? AnyShapeStyle(Color.white.opacity(0.8)) : AnyShapeStyle(Color(.separator)), lineWidth: 1)
                )
        }
    }
}

private struct ChipStyle: ViewModifier {
    let theme: AppTheme
    let context: MusicContext
    let isTagged: Bool

    func body(content: Content) -> some View {
        if theme == .rally {
            content
                .foregroundStyle(isTagged ? context.rallyTintText : Rally.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
                .background(RoundedRectangle(cornerRadius: 6).fill(isTagged ? context.rallyTint : Rally.card))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Rally.ink, lineWidth: 2))
                .background(RoundedRectangle(cornerRadius: 6).fill(isTagged ? Rally.ink : .clear).offset(x: 2, y: 2))
                .rotationEffect(.degrees(isTagged ? -1.5 : 0))
        } else {
            content
                .foregroundStyle(
                    isTagged
                        ? (theme == .y2k ? Color.white : Color(.systemBackground))
                        : (theme == .y2k ? Y2K.chromeDark : .primary)
                )
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
                .background(
                    Capsule().fill(
                        isTagged
                            ? (theme == .y2k
                                ? AnyShapeStyle(
                                    LinearGradient(colors: [Y2K.pink, Y2K.purple], startPoint: .leading, endPoint: .trailing))
                                : AnyShapeStyle(Color.primary))
                            : AnyShapeStyle(Color.clear)
                    )
                )
                .overlay(
                    Capsule().strokeBorder(
                        theme == .y2k ? AnyShapeStyle(Y2K.chromeGradient) : AnyShapeStyle(Color(.separator)),
                        lineWidth: 1
                    )
                )
        }
    }
}

private struct ProminentButton: ViewModifier {
    let theme: AppTheme

    func body(content: Content) -> some View {
        if theme == .rally {
            content.buttonStyle(RallyPillButtonStyle(isActive: true))
        } else {
            content.buttonStyle(.borderedProminent)
        }
    }
}
