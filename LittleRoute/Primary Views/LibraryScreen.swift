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

extension AudioPlayerManager {
    /// Keeps following the place, unlike playing one song by hand.
    func play(playlist id: Playlist.ID?, songs: [Song]) {
        let wasPaused = isPaused
        activate(playlist: id, songs: songs)
        if wasPaused { musicPlayPause() }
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
    @Environment(\.surface) private var surface
    @Environment(\.edgePadding) private var edgePadding
    @Query private var songs: [Song]
    @State private var viewedID: Playlist.ID?
    @State private var collection = Collection.all
    @State private var albums: [String: LibraryAlbum] = [:]
    @State private var album: LibraryAlbum?
    @State private var searchInput: String?
    @State private var query = ""
    @FocusState private var searching: Bool
    @State private var drag = SongDrag()
    @State private var tagging = SongTagging()
    @State private var actions = SongActions()
    @State private var playlistActions = PlaylistActions()
    @State private var addingTo: Song?
    @State private var bubble: OpenBubble?
    @State private var playTap = 0

    init(path: Binding<[Route]>, sort: Binding<LibrarySort>) {
        _path = path
        _sort = sort
        _songs = Query(sort: sort.wrappedValue.descriptors)
        _viewedID = State(initialValue: AudioPlayerManager.shared.playlists.active?.id)
    }

    var body: some View {
        let library = songs.filter(\.isImported)
        let playlist = viewed
        let imported = playlist.map { library.filter($0.contains) } ?? library
        let shown = visible(imported)
        GeometryReader { proxy in
            let height = proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom
            VStack(spacing: 0) {
                header(shown, isEmpty: library.isEmpty)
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
                    Group {
                        if playlist != nil && imported.isEmpty && !library.isEmpty {
                            emptyPlaylist
                        } else {
                            list(imported: library, shown: shown, playlist: playlist)
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if !library.isEmpty { playButton.offset(y: Size.hit) }
                    }
                    .zIndex(1)
                    BubbleCluster(counts: counts(imported), drag: drag, onOpen: open)
                        .frame(maxWidth: 500)
                        .frame(height: height * (typeSize.isAccessibilitySize ? 0.36 : 0.44))
                        .padding(.bottom, -proxy.safeAreaInsets.bottom)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .safeAreaPadding(.trailing, edgePadding ?? 0)
        .ignoresSafeArea(.keyboard)
        .overlay {
            if edgePadding != nil { EdgeButtons { headerButtons(shown, isEmpty: library.isEmpty) } }
        }
        .accessibilityElement(children: .contain)
        .accessibilityHidden(bubble != nil)
        .overlay { DragGhost(drag: drag) }
        .overlay {
            if let bubble {
                BubbleScreen(context: bubble.context, songs: imported.filter { $0.isTagged(bubble.context) },
                             playlistID: playlist?.id,
                             tagging: tagging, actions: actions, onBack: closeBubble)
                    .transition(reduceMotion ? .identity : .bubble(from: bubble.origin, radius: bubble.radius))
            }
        }
        .coordinateSpace(SongDrag.space)
        .screen(.paper, colorScheme: bubble?.context.palette.colorScheme, swipesBack: bubble == nil)
        .sensoryFeedback(.selection, trigger: playTap)
        .dialogs(for: tagging)
        .dialogs(for: actions)
        .dialogs(for: playlistActions, songs: songs) { id in
            view(id)
            path.append(.playlistSongs(id))
        }
        .confirmationDialog("Add to", isPresented: Binding(
            get: { addingTo != nil }, set: { if !$0 { addingTo = nil } }
        ), titleVisibility: .visible, presenting: addingTo) { song in
            ForEach(MusicContext.allCases.filter { !song.isTagged($0) }, id: \.self) { context in
                Button(context.displayName) {
                    if tagging.add(context, to: [song]) { Walkthrough.performed(DragTip()) }
                }
            }
        }
        .task(id: searchInput) {
            if searchInput?.isEmpty == false {
                do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
            }
            query = searchInput ?? ""
        }
        .task(id: collection == .albums && !audio.isImporting ? library.map(\.songName) : nil) {
            guard collection == .albums, !audio.isImporting else { return }
            let index = await AlbumIndex.shared.read(library.map(\.songName))
            guard !Task.isCancelled else { return }
            albums = index
            if let album, !index.values.contains(album) { self.album = nil }
        }
    }

    // MARK: Header

    private func header(_ shown: [Song], isEmpty: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ScreenHeader(onBack: back) {
                if edgePadding == nil { headerButtons(shown, isEmpty: isEmpty) }
            }
            Group {
                if storeHealth.isDegraded {
                    ScreenTitle("Library").padding(.horizontal, Space.margin)
                } else if searchInput == nil {
                    PlaylistTitles(selectedTitle: narrowedTitle, playlists: audio.playlists.all,
                                   selectedID: viewed?.id, actions: playlistActions, onSelect: view)
                        .disabled(audio.isImporting)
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
                        .padding(.horizontal, Space.margin)
                }
            }
        }
    }

    @ViewBuilder
    private func headerButtons(_ shown: [Song], isEmpty: Bool) -> some View {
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
            addMenu(isEmpty: isEmpty)
        }
    }

    private var narrowedTitle: String? {
        album?.title ?? (viewed == nil ? collection.title : nil)
    }

    private var viewed: Playlist? { audio.playlists[viewedID] }

    private func view(_ id: Playlist.ID?) {
        guard id != viewed?.id else { return }
        collection = .all
        album = nil
        playTap += 1
        viewedID = id
    }

    private func addMenu(isEmpty: Bool) -> some View {
        Menu {
            Button("Add songs", systemImage: "music.note", action: musicPicker.open)
                .accessibilityIdentifier("importMusic")
            Button("Create playlist", systemImage: "music.note.list", action: playlistActions.create)
                .disabled(isEmpty)
        } label: {
            Icon(.add)
                .foregroundStyle(Palette.paper.ink)
                .frame(width: Size.hit, height: Size.hit)
                .modifier(ButtonFill())
                .contentShape(Rectangle())
        }
        .opacity(audio.isImporting ? 0.4 : 1)
        .disabled(audio.isImporting)
        .accessibilityLabel("Add")
        .accessibilityIdentifier("addMenu")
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
            Icon(.filter)
                .foregroundStyle(Palette.paper.ink)
                .frame(width: Size.hit, height: Size.hit)
                .modifier(ButtonFill())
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

    private func list(imported: [Song], shown: [Song], playlist: Playlist?) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                if showsTips(shown) { LibraryTips() }
                LazyVStack(spacing: 0) {
                    if imported.isEmpty && !audio.isImporting {
                        SquareRow {
                            ActionSquare(icon: .add, label: "Choose music from Files", primary: true, action: musicPicker.open)
                                .squareSpan(3)
                        }
                    } else if shown.isEmpty && !imported.isEmpty {
                        Text(query.isEmpty ? "Nothing here yet" : "No matches").type(.body)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else if collection == .albums && album == nil {
                        albumRows(shown)
                    } else {
                        ForEach(shown) { song in row(song, in: playlist) }
                    }
                    if let playlist, !imported.isEmpty, searchInput == nil, album == nil { addSongsRow(to: playlist) }
                }
            }
            .padding(.horizontal, Space.margin)
            .padding(.vertical, Space.s)
        }
        .scrollIndicators(.hidden)
        .fadesAtEdges()
    }

    private func showsTips(_ shown: [Song]) -> Bool {
        Walkthrough.isEnabled && !shown.isEmpty && bubble == nil && searchInput == nil && audio.importSession == nil
            && (collection != .albums || album != nil)
    }

    private var emptyPlaylist: some View {
        Button { if let viewedID { path.append(.playlistSongs(viewedID)) } } label: {
            HStack(spacing: 0) {
                Icon(.add, size: 20)
                Text(verbatim: "\u{a0}\u{a0}\u{a0}\u{a0}").type(.label).accessibilityHidden(true)
                Text("Add songs").type(.label)
                    .multilineTextAlignment(.leading)
            }
            .padding(.horizontal, Space.margin)
            .padding(.vertical, Space.m)
            .surface(in: Capsule())
        }
        .buttonStyle(PlayerButtonStyle())
        .disabled(audio.isImporting)
        .accessibilityIdentifier("addSongsToPlaylist")
        .padding(.horizontal, Space.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var playButton: some View {
        let id = viewed?.songIDs.isEmpty == false ? viewed?.id : nil
        return Button {
            playTap += 1
            audio.play(playlist: id, songs: songs)
        } label: {
            Icon(.play, size: 20)
                .foregroundStyle(surface == .solid ? Palette.paper.ground : Palette.paper.ink)
                .frame(width: Size.hit, height: Size.hit)
                .surface(\.ink, in: Circle())
        }
        .buttonStyle(PlayerButtonStyle())
        .disabled(audio.isImporting)
        .accessibilityLabel("Play from \(audio.playlists[id]?.name ?? "Library")")
        .accessibilityAddTraits(audio.playlists.active?.id == id ? .isSelected : [])
        .accessibilityIdentifier("playPlaylist")
        .padding(.trailing, Space.gutter)
    }

    private func addSongsRow(to playlist: Playlist) -> some View {
        Button { path.append(.playlistSongs(playlist.id)) } label: {
            HStack(spacing: Space.m) {
                Icon(.add, size: 20)
                    .frame(width: Size.hit, height: Size.hit)
                    .surface(in: Circle())
                Text("Add songs to this playlist").type(.label)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlayerButtonStyle())
        .disabled(audio.isImporting)
        .accessibilityIdentifier("addSongsToPlaylist")
    }

    private func row(_ song: Song, in playlist: Playlist?) -> some View {
        let isCurrent = audio.currentSong?.songName == song.songName
        return Button { play(song) } label: {
            SongRow(song: song, isCurrent: isCurrent, isPlaying: !audio.isPaused, showsContexts: true)
        }
        .buttonStyle(PlayerButtonStyle(dimsWhenDisabled: false))
        .opacity(drag.song?.persistentModelID == song.persistentModelID ? 0.25 : 1)
        .gesture(HoldToDrag(song: song, drag: drag, isEnabled: !audio.isImporting, onDrop: drop))
        .songMenu(song, actions: actions, onOpen: drag.cancel, onRemoveFromPlaylist: playlist.map { playlist in
            { audio.editPlaylists(songs: songs) { $0.remove(song.listeningID, from: playlist.id) } }
        })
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
        ContextHold.hold()
        audio.playlists.activate(viewed?.id)
        audio.playFromLibrary(song, songs: audio.playable(songs))
    }

    // MARK: Bubbles

    private func drop() {
        guard let (song, context) = drag.drop() else { return }
        if tagging.add(context, to: [song]) {
            drag.pop(context)
            Walkthrough.performed(DragTip())
        }
    }

    private func open(_ context: MusicContext, at origin: CGPoint, radius: CGFloat) {
        searching = false
        Walkthrough.performed(BubbleTip())
        withAnimation(reduceMotion ? nil : Motion.bubble) {
            bubble = OpenBubble(context: context, origin: origin, radius: radius)
        }
    }

    private func closeBubble() {
        withAnimation(reduceMotion ? nil : Motion.bubble) { bubble = nil }
    }
}
