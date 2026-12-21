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
    private enum Page: String, CaseIterable {
        case songs = "Songs", contexts = "Contexts", albums = "Albums"
    }
    @State private var page = Page.songs
    @State private var albums: [String: LibraryAlbum] = [:]
    @State private var selectedAlbum: LibraryAlbum?
    @State private var indexing = false
    @State private var dropMessage: String?
    @State private var collapsed: Set<MusicContext> = []
    @State private var highlighted: MusicContext?
    @State private var dragToken = UUID()
    @State private var draggedIDs: Set<PersistentIdentifier> = []
    @State private var saveError: String?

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
            || (page == .albums && albums[song.songName]?.title.localizedStandardContains(searchText) == true)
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
        let results = visibleSongs(imported)
        let visible = page == .albums && selectedAlbum != nil
            ? results.filter { albums[$0.songName] == selectedAlbum } : results
        return NavigationStack {
            librarySurface(imported: imported, visible: visible)
                .toolbar { libraryToolbar(visible, empty: imported.isEmpty) }
        }
        .tint(.black)
    }

    private func librarySurface(imported: [Song], visible: [Song]) -> some View {
        let albumNames: [String]? = page == .albums && !audioManager.isImporting ? imported.map(\.songName) : nil
        return libraryPage(imported: imported, visible: visible)
            .navigationTitle("My Music")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar, .bottomBar)
            .foregroundStyle(.black)
            .fontWidth(.condensed)
            .sensoryFeedback(.selection, trigger: selection)
            .sensoryFeedback(.selection, trigger: playbackFeedback)
            .task(id: albumNames) {
                guard let albumNames else { return }
                indexing = true
                let index = await AlbumIndex.shared.read(albumNames)
                guard !Task.isCancelled else { return }
                albums = index
                if let selectedAlbum, !index.values.contains(selectedAlbum) { self.selectedAlbum = nil }
                indexing = false
            }
            .modifier(LibrarySearch(query: $searchText))
            .safeAreaInset(edge: .top) {
                if !storeHealth.isDegraded && !imported.isEmpty { collectionPicker }
            }
            .safeAreaInset(edge: .bottom) {
                if !storeHealth.isDegraded { importStatus(imported) }
            }
    }

    private func libraryPage(imported: [Song], visible: [Song]) -> some View {
        ZStack {
                theme.paperColor.ignoresSafeArea()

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
                            .font(.headline)
                            .disabled(audioManager.isImporting)
                    }
                } else if page == .albums && (indexing || audioManager.isImporting) {
                    ProgressView("Reading albums")
                } else if visible.isEmpty {
                    ContentUnavailableView {
                        Label("No matching songs", systemImage: "magnifyingglass")
                    } description: {
                        Text("Try another collection, title, artist, filename or context.")
                    } actions: {
                        Button("Clear Search and Filter") {
                            searchText = ""; filter = nil; collection = .all; selectedAlbum = nil
                        }
                    }
                } else if page == .contexts {
                    contextSections(visible)
                } else if page == .albums, selectedAlbum == nil {
                    albumGrid(visible)
                } else if let selectedAlbum, page == .albums {
                    VStack(spacing: 0) {
                        Button { self.selectedAlbum = nil } label: {
                            Label(selectedAlbum.title, systemImage: "chevron.left")
                                .font(.headline).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(PlayerButtonStyle(pressedScale: 0.98)).padding(.horizontal)
                        songList(visible)
                    }
                } else {
                    songList(visible)
                }
            }
            .sheet(isPresented: $showTags) {
                let targets = imported.filter { selection.contains($0.persistentModelID) }
                NavigationStack {
                    ScrollView {
                        TagEditor(targets: targets, library: songs).padding()
                    }
                    .background(theme.paperColor.ignoresSafeArea())
                    .toolbarBackground(.hidden, for: .navigationBar)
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
                    .background(theme.paperColor.ignoresSafeArea())
                    .toolbarBackground(.hidden, for: .navigationBar)
                    .navigationTitle("Library Report")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Done") { showReport = false } }
                }
            }
            .alert("Could not save tags", isPresented: Binding(
                get: { saveError != nil },
                set: { if !$0 { saveError = nil } }
            )) { Button("OK") {} } message: { Text(saveError ?? "") }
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

    @ToolbarContentBuilder
    private func libraryToolbar(_ visible: [Song], empty: Bool) -> some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("Done") { dismiss() }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button(selecting ? "Cancel" : "Select") {
                selecting.toggle()
                selection.removeAll()
            }
            .disabled(storeHealth.isDegraded || empty || audioManager.isImporting)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button("Import MP3s") { beginImport() }
                Button("Replace Matching Imports") { beginImport(replace: true) }
            } label: {
                Label { Text("Import") } icon: { RouteIcon(.add, size: 18) }
            }
            .disabled(storeHealth.isDegraded || audioManager.isImporting || selecting)
        }
        ToolbarItemGroup(placement: .bottomBar) {
            if selecting {
                Button("Select Visible") {
                    let results = visible.filter { song in
                        guard page == .contexts, !collapsed.isEmpty else { return true }
                        let tags = song.taggedContexts
                        return tags.isEmpty || !collapsed.isSuperset(of: tags)
                    }
                    selection.formUnion(results.map(\.persistentModelID))
                }
                .disabled(visible.isEmpty || (page == .albums && indexing))
                Spacer()
                Button("Tag Selected (\(selection.count))") { showTags = true }
                    .disabled(selection.isEmpty)
            }
        }
    }

    private var collectionPicker: some View {
        VStack(spacing: 0) {
            HStack {
                ScrollView(.horizontal) {
                    HStack(spacing: 18) {
                        ForEach(Page.allCases, id: \.self) { item in
                            tab(item.rawValue, active: page == item) {
                                selectedAlbum = nil
                                page = item
                            }
                        }
                    }
                    .font(.routeTitle)
                    .tracking(-1.4)
                }
                .scrollIndicators(.hidden)
                Menu {
                    Picker("Sort songs", selection: $sortByArtist) {
                        Text("Title").tag(false)
                        Text("Artist").tag(true)
                    }
                } label: {
                    RouteIcon(.sort, size: 21).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Sort songs")
                .disabled(collection == .recent)
            }
            ScrollView(.horizontal) {
                HStack(spacing: 18) {
                    ForEach(CollectionFilter.allCases, id: \.self) { item in
                        tab(item.rawValue, active: collection == item) { collection = item }
                    }
                    Divider().frame(height: 16)
                    tab("All contexts", active: filter == nil) { filter = nil }
                    ForEach(MusicContext.allCases, id: \.self) { context in
                        tab(context.tagName, active: filter == context) {
                            filter = filter == context ? nil : context
                        }
                    }
                }
                .font(.headline)
                .tracking(-0.5)
            }
            .scrollIndicators(.hidden)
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
        .background { barBackground }
    }

    private func tab(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(PlayerButtonStyle(pressedScale: 0.95))
            .sensoryFeedback(.selection, trigger: active) { _, selected in selected }
            .opacity(active ? 1 : 0.56)
            .frame(minHeight: 44)
            .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var barBackground: some View {
        theme.paperColor.ignoresSafeArea(edges: .horizontal)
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

    private func songList(_ visible: [Song]) -> some View {
        List {
            if page == .songs && !selecting && searchText.isEmpty {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 12) {
                        ForEach(visible.prefix(12), id: \.persistentModelID) { song in
                            Button { play(song) } label: {
                                AlbumArtwork(song: song, size: 148, theme: theme)
                            }
                            .buttonStyle(PlayerButtonStyle(pressedScale: 0.98))
                            .accessibilityLabel("Play \(song.title)")
                            .disabled(audioManager.isImporting)
                        }
                    }
                }
                .frame(height: 148)
                .scrollIndicators(.hidden)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 18, trailing: 0))
            }
            ForEach(visible, id: \.persistentModelID) { song in
                songRow(song)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        deleteButton(song)
                    }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func deleteButton(_ song: Song) -> some View {
        Button(role: .destructive) { pendingDeletion = song } label: {
            Label("Delete", systemImage: "trash")
        }
        .disabled(audioManager.isImporting || selecting)
    }

    private func albumGrid(_ visible: [Song]) -> some View {
        let groups = Dictionary(grouping: visible) { albums[$0.songName] ?? .unknown }
        return ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 14)], spacing: 20) {
                ForEach(groups.keys.sorted(), id: \.self) { album in
                    if let tracks = groups[album], let first = tracks.first {
                        Button { selectedAlbum = album } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Color.clear.aspectRatio(1, contentMode: .fit).overlay {
                                    GeometryReader { proxy in
                                        AlbumArtwork(song: first, size: proxy.size.width, theme: theme)
                                    }
                                }
                                Text(album.title).font(.headline).lineLimit(2)
                                Text([album.artist, "\(tracks.count) tracks"].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption).lineLimit(1)
                            }.multilineTextAlignment(.leading)
                        }
                        .buttonStyle(PlayerButtonStyle(pressedScale: 0.97))
                    }
                }
            }.padding()
        }
    }

    private func contextSections(_ visible: [Song]) -> some View {
        let untagged = visible.filter { $0.taggedContexts.isEmpty }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !untagged.isEmpty {
                    Section {
                        dragRows(untagged)
                    } header: {
                        Text("Untagged \(untagged.count)").font(.title2.bold())
                            .accessibilityAddTraits(.isHeader)
                    }
                }
                ForEach(MusicContext.allCases, id: \.self) { context in
                    let members = visible.filter { $0.isTagged(context) }
                    Section {
                        if !collapsed.contains(context) {
                            dragRows(members)
                        }
                    } header: {
                        dropHeader(context, count: members.count)
                    }
                }
            }
            .padding(.horizontal)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(dropMessage ?? (selection.isEmpty ? "Drag songs to a bubble to add a tag" : "Drop a selection or tap a bubble to tag it"))
                    .font(.footnote.bold()).padding(.horizontal)
                ScrollView(.horizontal) {
                    HStack(spacing: 9) {
                        ForEach(MusicContext.allCases, id: \.self) { context in
                            contextBubble(context, count: visible.lazy.filter { $0.isTagged(context) }.count)
                        }
                    }
                    .padding(.horizontal).padding(.vertical, 10)
                }
                .scrollIndicators(.hidden)
            }
            .background(theme.paperColor)
        }
        .sensoryFeedback(.success, trigger: dropMessage) { _, message in message != nil }
        .task(id: dropMessage) {
            guard dropMessage != nil else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            dropMessage = nil
        }
    }

    private func contextBubble(_ context: MusicContext, count: Int) -> some View {
        let targeted = highlighted == context
        return Button {
            if selecting && !selection.isEmpty {
                _ = assign(selection, to: context)
            } else {
                filter = filter == context ? nil : context
            }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: context.iconName).font(.title3.bold())
                Text(context.tagName).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.7)
                Text(count.formatted()).font(.caption2.bold().monospacedDigit())
            }
            .frame(width: 88, height: 88)
            .routeGlass(in: Circle(), tint: context.tintColor.opacity(targeted ? 0.72 : 0.38))
            .overlay(alignment: .topTrailing) {
                if targeted || filter == context {
                    Image(systemName: targeted ? "plus" : "checkmark")
                        .font(.caption.bold()).frame(width: 24, height: 24)
                        .background(.white, in: Circle())
                        .accessibilityHidden(true)
                }
            }
            .scaleEffect(targeted && !reduceMotion ? 1.1 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: targeted)
        }
        .buttonStyle(PlayerButtonStyle())
        .accessibilityHint(selection.isEmpty ? "Filter by this context" : "Add this context to selected songs")
        .accessibilityIdentifier("contextBubble.\(context.storageKey)")
        .dropDestination(for: String.self) { tokens, _ in
            acceptDrop(tokens, into: context)
        } isTargeted: { active in
            if active { highlighted = context }
            else if highlighted == context { highlighted = nil }
        }
    }

    private func dragRows(_ members: [Song]) -> some View {
        ForEach(members, id: \.persistentModelID) { song in
            songRow(song)
                .padding(.vertical, 6)
                .onDrag {
                    // Only an opaque, one-use token leaves the view, never song metadata.
                    let token = UUID()
                    dragToken = token
                    let id = song.persistentModelID
                    draggedIDs = selecting && selection.contains(id) ? selection : [id]
                    return NSItemProvider(object: token.uuidString as NSString)
                }
        }
    }

    private func dropHeader(_ context: MusicContext, count: Int) -> some View {
        let header = HStack(alignment: .firstTextBaseline) {
            Text(context.tagName).font(.title2.bold())
            Text("\(count)").font(.headline)
            Spacer()
            if count > 0 {
                Image(systemName: collapsed.contains(context) ? "chevron.right" : "chevron.down")
            } else {
                Text("Drop here").font(.footnote)
            }
        }
        .frame(minHeight: 50)
        .contentShape(Rectangle())

        return Group {
            if count == 0 {
                header
            } else {
                Button {
                    collapsed.formSymmetricDifference([context])
                } label: { header }
                .buttonStyle(PlayerButtonStyle(pressedScale: 0.98))
                .sensoryFeedback(.selection, trigger: collapsed.contains(context))
            }
        }
        .accessibilityAddTraits(.isHeader)
        .background(.black.opacity(highlighted == context ? 0.18 : 0))
        .dropDestination(for: String.self) { tokens, _ in
            acceptDrop(tokens, into: context)
        } isTargeted: { active in
            if active { highlighted = context }
            else if highlighted == context { highlighted = nil }
        }
    }

    private func acceptDrop(_ tokens: [String], into context: MusicContext) -> Bool {
        guard tokens == [dragToken.uuidString] else { return false }
        defer { draggedIDs.removeAll(); highlighted = nil }
        return assign(draggedIDs, to: context)
    }

    private func assign(_ ids: Set<PersistentIdentifier>, to context: MusicContext) -> Bool {
        guard !ids.isEmpty, !storeHealth.isDegraded, !audioManager.isImporting else { return false }
        let targets = songs.filter { $0.isImported && ids.contains($0.persistentModelID) }
        guard targets.count == ids.count else {
            saveError = "The selection changed. Select the songs again."
            return false
        }
        saveError = saveTags(context, tagged: true, targets: targets, library: songs, modelContext: modelContext)
        guard saveError == nil else { return false }
        collapsed.remove(context)
        dropMessage = "\(targets.count) tagged · \(context.tagName)"
        return true
    }

    private func songRow(_ song: Song) -> some View {
        let id = song.persistentModelID
        let isExpanded = expandedSongs.contains(id)
        let isSelected = selection.contains(id)
        return VStack(alignment: .leading, spacing: 10) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 4))
            layout {
                songDetails(song, selected: isSelected)
                if !selecting {
                    HStack(spacing: 0) {
                        Button {
                            withAnimation(reduceMotion ? nil : .snappy) {
                                expandedSongs.formSymmetricDifference([id])
                            }
                        } label: {
                            RouteIcon(.tag, size: 20)
                                .foregroundStyle(isExpanded ? theme.paperColor : Color.black)
                                .padding(7).background(isExpanded ? Color.black : .clear, in: Circle())
                        }
                        .accessibilityLabel("Tags for \(song.title)")
                        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
                        let favorite = audioManager.history.favorites.contains(song.listeningID)
                        Menu {
                            Button {
                                audioManager.history.toggleFavorite(song.listeningID)
                            } label: {
                                Label(favorite ? "Remove Favorite" : "Add Favorite", systemImage: favorite ? "heart.fill" : "heart")
                            }
                            Button {
                                contextLocked = true
                                audioManager.playNext(song)
                                playbackFeedback.toggle()
                            } label: {
                                Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward")
                            }
                            .disabled(audioManager.currentSong?.songName == song.songName)
                            deleteButton(song)
                        } label: {
                            RouteIcon(.more, size: 21).frame(width: 44, height: 44)
                        }
                        .sensoryFeedback(.selection, trigger: favorite)
                        .accessibilityLabel("More actions for \(song.title)")
                    }
                }
            }
            .buttonStyle(PlayerButtonStyle())
            .disabled(storeHealth.isDegraded || audioManager.isImporting)
            .sensoryFeedback(.selection, trigger: isExpanded)

            if isExpanded && !selecting {
                Text("Imported audio: \(song.songName).mp3")
                    .font(.caption)
                TagEditor(targets: [song], library: songs)
            }
        }
    }

    private func play(_ song: Song) {
        contextLocked = true
        audioManager.playFromLibrary(song, songs: songs)
        playbackFeedback.toggle()
    }

    private func songDetails(_ song: Song, selected: Bool) -> some View {
        Button {
            if selecting {
                selection.formSymmetricDifference([song.persistentModelID])
            } else {
                play(song)
            }
        } label: {
            HStack(spacing: 12) {
                AlbumArtwork(song: song, size: 54, theme: theme).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title)
                        .font(.headline.bold())
                        .tracking(-0.5)
                    Text(song.artist ?? "Unknown Artist")
                        .font(.subheadline)
                        .foregroundStyle(.black.opacity(0.7))
                    if song.taggedContexts.isEmpty {
                        Label("No tags · manual play only", systemImage: "exclamationmark.triangle")
                            .font(.caption)
                    }
                }
                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                Spacer(minLength: 0)
                if selecting {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlayerButtonStyle(pressedScale: 0.98))
        .accessibilityValue(selecting ? (selected ? "Selected" : "Not selected") : "")
        .accessibilityHint(selecting ? "Toggles selection." : "Plays this song and locks the queue.")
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
            tagGroup("Automatic places", [.beach, .gym, .restaurant, .store, .park, .city, .nightlife])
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
            Text(label)
                .font(.headline)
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
                Text(context.tagName)
            }
            .font(.subheadline.bold())
            .lineLimit(2)
            .minimumScaleFactor(0.75)
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(.black)
            .background(.black.opacity(isTagged ? 0.16 : 0.05))
            .contentShape(Rectangle())
        }
        .buttonStyle(PlayerButtonStyle(pressedScale: 0.95))
        .sensoryFeedback(.selection, trigger: count)
        .accessibilityLabel(context.tagName)
        .accessibilityValue(isTagged ? "On" : (count == 0 ? "Off" : "Partially selected"))
        .accessibilityHint(isTagged ? "Removes this tag." : "Adds this tag.")
    }

    private func save(_ context: MusicContext, tagged: Bool) {
        guard !storeHealth.isDegraded, !audioManager.isImporting else { return }
        saveError = saveTags(context, tagged: tagged, targets: targets, library: library, modelContext: modelContext)
    }
}

@MainActor
private func saveTags(_ context: MusicContext, tagged: Bool, targets: [Song],
                      library: [Song], modelContext: ModelContext) -> String? {
    let changed = targets.filter { $0.isTagged(context) != tagged }
    guard !changed.isEmpty else { return nil }
    let previousTags = changed.map(\.locations)
    for song in changed { song.setTagged(context, tagged) }
    do {
        try modelContext.save()
        let audioManager = AudioPlayerManager.shared
        audioManager.reloadQueue(newContext: audioManager.currentContext,
                                 shuffle: audioManager.isShuffled, songs: library)
        return nil
    } catch {
        for (song, tags) in zip(changed, previousTags) { song.locations = tags }
        return "\(error.localizedDescription) Your previous tags were restored. Try again."
    }
}
