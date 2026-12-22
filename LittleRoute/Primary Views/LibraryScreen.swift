import SwiftUI
import SwiftData

/// Every song on top, every context as a bubble below. Drag one onto the other.
struct LibraryScreen: View {
    @Binding var path: [Route]
    @State private var sort = LibrarySort.title

    var body: some View {
        LibraryContent(path: $path, sort: $sort)
    }
}

enum LibrarySort: String, CaseIterable {
    case title = "Title", artist = "Artist"

    var descriptors: [SortDescriptor<Song>] {
        let title = SortDescriptor(\Song.title, comparator: .localizedStandard)
        let artist = SortDescriptor(\Song.artist, comparator: .localizedStandard)
        return (self == .title ? [title, artist] : [artist, title]) + [SortDescriptor(\Song.songName)]
    }
}

private enum Collection: String, CaseIterable {
    case all = "All songs", favorites = "Favorites", recent = "Recent", albums = "Albums"

    var title: String { self == .all ? "Library" : rawValue }
}

private struct LibraryContent: View {
    private struct OpenBubble: Equatable {
        let context: MusicContext
        let origin: CGPoint
        let radius: CGFloat
    }

    @Binding var path: [Route]
    @Binding var sort: LibrarySort
    private let audio = AudioPlayerManager.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelStoreHealth) private var storeHealth
    @Environment(\.musicPicker) private var musicPicker
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("contextLocked") private var contextLocked = false
    @Query private var songs: [Song]
    @State private var collection = Collection.all
    @State private var albums: [String: LibraryAlbum] = [:]
    @State private var album: LibraryAlbum?
    @State private var searchInput: String?
    @State private var query = ""
    @FocusState private var searching: Bool
    @State private var drag = SongDrag()
    @State private var tagging = SongTagging()
    @State private var actions = SongActions()
    @State private var addingTo: Song?
    @State private var bubble: OpenBubble?
    @State private var playTap = 0
    @State private var isScrolled = false

    init(path: Binding<[Route]>, sort: Binding<LibrarySort>) {
        _path = path
        _sort = sort
        _songs = Query(sort: sort.wrappedValue.descriptors)
    }

    var body: some View {
        let imported = songs.filter(\.isImported)
        let shown = visible(imported)
        GeometryReader { proxy in
            let height = proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom
            VStack(spacing: 0) {
                header(shown, isEmpty: imported.isEmpty)
                if storeHealth.isDegraded {
                    Text("Your library can't be opened. Nothing was deleted. Close LittleRoute and open it again.")
                        .type(.body).padding(Space.margin)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .accessibilityIdentifier("libraryUnavailable")
                } else {
                    if let session = audio.importSession {
                        ImportBar(session: session, onStop: audio.cancelImport, onOpen: { path.append(.imported) },
                                  onDismiss: audio.clearImportSession)
                    }
                    list(imported: imported, shown: shown)
                    BubbleCluster(counts: counts(imported), drag: drag, onOpen: open)
                        .frame(maxWidth: 500)
                        .frame(height: height * (typeSize.isAccessibilitySize ? 0.36 : 0.44))
                        .padding(.bottom, -proxy.safeAreaInsets.bottom)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .ignoresSafeArea(.keyboard)
        .accessibilityElement(children: .contain)
        .accessibilityHidden(bubble != nil)
        .overlay { DragGhost(drag: drag) }
        .overlay {
            if let bubble {
                BubbleScreen(context: bubble.context, songs: imported.filter { $0.isTagged(bubble.context) },
                             tagging: tagging, actions: actions, onBack: closeBubble)
                    .transition(reduceMotion ? .identity : .bubble(from: bubble.origin, radius: bubble.radius))
            }
        }
        .coordinateSpace(SongDrag.space)
        .screen(.paper, colorScheme: bubble?.context.palette.colorScheme, swipesBack: bubble == nil)
        .sensoryFeedback(.selection, trigger: playTap)
        .dialogs(for: tagging)
        .dialogs(for: actions)
        .confirmationDialog("Add to", isPresented: Binding(
            get: { addingTo != nil }, set: { if !$0 { addingTo = nil } }
        ), titleVisibility: .visible, presenting: addingTo) { song in
            ForEach(MusicContext.allCases.filter { !song.isTagged($0) }, id: \.self) { context in
                Button(context.displayName) { tagging.add(context, to: [song]) }
            }
        }
        .task(id: searchInput) {
            if searchInput?.isEmpty == false {
                do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
            }
            query = searchInput ?? ""
        }
        .task(id: collection == .albums && !audio.isImporting ? imported.map(\.songName) : nil) {
            guard collection == .albums, !audio.isImporting else { return }
            let index = await AlbumIndex.shared.read(imported.map(\.songName))
            guard !Task.isCancelled else { return }
            albums = index
            if let album, !index.values.contains(album) { self.album = nil }
        }
    }

    // MARK: Header

    private func header(_ shown: [Song], isEmpty: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ScreenHeader(onBack: back) {
                if !storeHealth.isDegraded {
                    IconButton(icon: searchInput == nil ? .search : .close,
                               label: searchInput == nil ? "Search" : "Close search") {
                        searchInput = searchInput == nil ? "" : nil
                        searching = searchInput != nil
                    }
                    filterMenu
                    IconButton(icon: .contexts, label: "Edit contexts") {
                        path.append(.contexts(shown.map(\.persistentModelID), selected: album != nil))
                    }
                    .disabled(shown.isEmpty || audio.isImporting)
                    IconButton(icon: .add, label: "Import music", action: musicPicker.open)
                        .disabled(audio.isImporting)
                        .accessibilityIdentifier("importMusic")
                }
            }
            Group {
                if searchInput == nil {
                    ScreenTitle(album?.title ?? collection.title)
                } else {
                    TextField("", text: Binding(
                        get: { searchInput ?? "" },
                        // The field writes once more as it loses focus, after search has closed.
                        set: { if searchInput != nil { searchInput = $0 } }
                    ))
                        .type(.display)
                        .tint(Palette.paper.accent)
                        .focused($searching)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .accessibilityLabel("Search")
                }
            }
            .padding(.horizontal, Space.margin)
        }
    }

    private var filterMenu: some View {
        Menu {
            Picker("Show", selection: Binding(get: { collection }, set: { collection = $0; album = nil })) {
                ForEach(Collection.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if collection == .recent {
                let plays = audio.history.plays
                Section("Last \(plays.count) plays, \(Set(plays).count) songs") {
                    Button("Clear history", role: .destructive) { audio.history.clearPlays() }
                        .disabled(plays.isEmpty)
                }
            } else {
                Picker("Sort by", selection: $sort) {
                    ForEach(LibrarySort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }
        } label: {
            Icon(.settings)
                .foregroundStyle(Palette.paper.ink)
                .frame(width: Size.hit, height: Size.hit)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Filter and sort")
        .accessibilityValue(collection.rawValue)
        .accessibilityIdentifier("libraryFilter")
    }

    private func back() {
        if album != nil { album = nil } else { dismiss() }
    }

    // MARK: Songs

    private func matches(_ song: Song) -> Bool {
        query.isEmpty || song.title.localizedStandardContains(query)
            || (song.artist ?? "").localizedStandardContains(query)
            || song.songName.localizedStandardContains(query)
            || (collection == .albums && albums[song.songName]?.title.localizedStandardContains(query) == true)
    }

    private func visible(_ imported: [Song]) -> [Song] {
        switch collection {
        case .all: return query.isEmpty ? imported : imported.filter(matches)
        case .favorites:
            return imported.filter { audio.history.favorites.contains($0.listeningID) && matches($0) }
        case .recent:
            var byID = Dictionary(imported.filter(matches).map { ($0.listeningID, $0) }, uniquingKeysWith: { first, _ in first })
            return audio.history.plays.compactMap { byID.removeValue(forKey: $0) }
        case .albums:
            return imported.filter { (album == nil || (albums[$0.songName] ?? .unknown) == album) && matches($0) }
        }
    }

    private func counts(_ imported: [Song]) -> [MusicContext: Int] {
        imported.reduce(into: [:]) { counts, song in
            for context in song.taggedContexts { counts[context, default: 0] += 1 }
        }
    }

    private func list(imported: [Song], shown: [Song]) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if imported.isEmpty && !audio.isImporting {
                    SquareRow {
                        ActionSquare(icon: .add, label: "Choose MP3s from Files", primary: true, action: musicPicker.open)
                            .squareSpan(3)
                    }
                } else if shown.isEmpty && !imported.isEmpty {
                    Text(query.isEmpty ? "Nothing here yet" : "No matches").type(.body)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if collection == .albums && album == nil {
                    albumRows(shown)
                } else {
                    ForEach(shown) { song in row(song) }
                }
            }
            .padding(.horizontal, Space.margin)
            .padding(.vertical, Space.s)
        }
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: Bool.self) {
            $0.contentOffset.y + $0.contentInsets.top > 1
        } action: { _, scrolled in
            withAnimation(.easeOut(duration: 0.2)) { isScrolled = scrolled }
        }
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(isScrolled ? 0 : 1), .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: 24)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 36)
            }
        }
    }

    private func row(_ song: Song) -> some View {
        let isCurrent = audio.currentSong?.songName == song.songName
        return Button { play(song) } label: {
            SongRow(song: song, isCurrent: isCurrent, isPlaying: !audio.isPaused, showsContexts: true)
        }
        .buttonStyle(PlayerButtonStyle(dimsWhenDisabled: false))
        .opacity(drag.song?.persistentModelID == song.persistentModelID ? 0.25 : 1)
        .gesture(HoldToDrag(song: song, drag: drag, isEnabled: !audio.isImporting, onDrop: drop))
        .songMenu(song, actions: actions, onOpen: drag.cancel)
        .disabled(audio.isImporting)
        .accessibilityAction(named: "Add to") { addingTo = song }
        .accessibilityIdentifier("song.\(song.songName)")
    }

    private func albumRows(_ shown: [Song]) -> some View {
        let groups = Dictionary(grouping: shown) { albums[$0.songName] ?? .unknown }
        return ForEach(groups.keys.sorted(), id: \.self) { album in
            Button { self.album = album } label: {
                ListRow(title: album.title, detail: album.artist ?? "Unknown artist") {
                    Cover(song: groups[album]?.first, size: Size.hit)
                } trailing: {
                    Text("\(groups[album]?.count ?? 0)").type(.time).modifier(SubInk())
                }
            }
            .buttonStyle(PlayerButtonStyle())
        }
    }

    private func play(_ song: Song) {
        playTap += 1
        contextLocked = true
        audio.playFromLibrary(song, songs: songs)
    }

    // MARK: Bubbles

    private func drop() {
        guard let (song, context) = drag.drop() else { return }
        if tagging.add(context, to: [song]) { drag.pop(context) }
    }

    private func open(_ context: MusicContext, at origin: CGPoint, radius: CGFloat) {
        searching = false
        withAnimation(reduceMotion ? nil : Motion.bubble) {
            bubble = OpenBubble(context: context, origin: origin, radius: radius)
        }
    }

    private func closeBubble() {
        withAnimation(reduceMotion ? nil : Motion.bubble) { bubble = nil }
    }
}
