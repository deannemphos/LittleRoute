import Accessibility
import SwiftUI
import SwiftData

/// Contexts song by song, or for many songs at once.
struct ContextsScreen: View {
    /// Songs to show, in order. Empty shows the whole library.
    let songIDs: [PersistentIdentifier]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(filter: #Predicate<Song> { $0.isImported },
           sort: [SortDescriptor(\Song.title, comparator: .localizedStandard), SortDescriptor(\Song.songName)])
    private var library: [Song]
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var tagging = SongTagging()
    @State private var suggestions = ContextSuggestions()
    private let audio = AudioPlayerManager.shared
    @State private var expanded: Set<PersistentIdentifier> = []
    @State private var selecting: Bool
    @State private var selection: Set<PersistentIdentifier>
    @State private var panelHeight: CGFloat = 0

    init(songIDs: [PersistentIdentifier] = [], selected: Bool = false) {
        self.songIDs = songIDs
        _selecting = State(initialValue: selected)
        _selection = State(initialValue: selected ? Set(songIDs) : [])
    }

    var body: some View {
        let songs = shown
        let chosen = songs.filter { selection.contains($0.persistentModelID) }
        let suggested = selecting ? [] : suggestions.additions(for: songs).map(\.song.persistentModelID)
        let animation: Animation? = reduceMotion ? nil : .snappy
        VStack(spacing: 0) {
            ScreenHeader(title: chosen.isEmpty ? "Contexts" : "\(chosen.count)", onBack: { dismiss() }) {
                if !suggested.isEmpty {
                    IconButton(icon: .suggest, label: "Select songs with suggestions") {
                        withAnimation(animation) {
                            selecting = true
                            selection = Set(suggested)
                        }
                    }
                }
                IconButton(icon: selecting ? .close : .select, label: selecting ? "Stop selecting" : "Select songs") {
                    withAnimation(animation) {
                        selecting.toggle()
                        selection.removeAll()
                    }
                }
            }
            ScrollView {
                LazyVStack(spacing: Space.gutter) {
                    ForEach(songs) { song in card(song, animation: animation) }
                }
                .padding(.horizontal, Space.margin)
                .padding(.top, Space.l)
                .padding(.bottom, chosen.isEmpty ? Space.margin : panelHeight + Space.xl)
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
        }
        .overlay(alignment: .bottom) {
            if !chosen.isEmpty {
                panel(chosen, animation: animation).transition(reduceMotion ? .identity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .screen(.paper)
        .sensoryFeedback(.selection, trigger: selection)
        .dialogs(for: tagging)
        .task(id: [library.count, audio.isImporting ? 1 : 0]) {
            guard !audio.isImporting else { return }
            await suggestions.find(for: shown, in: audio.musicDirectory)
        }
    }

    private var shown: [Song] {
        guard !songIDs.isEmpty else { return library }
        let byID = Dictionary(library.map { ($0.persistentModelID, $0) }, uniquingKeysWith: { first, _ in first })
        return songIDs.compactMap { byID[$0] }
    }

    private func card(_ song: Song, animation: Animation?) -> some View {
        let id = song.persistentModelID
        return SongContextCard(song: song, isOpen: expanded.contains(id),
                               isSelected: selecting ? selection.contains(id) : nil,
                               suggested: suggestions.contexts(for: song)) {
            withAnimation(animation) {
                if selecting { selection.formSymmetricDifference([id]) } else { expanded.formSymmetricDifference([id]) }
            }
        } onToggle: { toggle($0, for: [song]) }
    }

    /// A suggestion goes first to the songs it was made for; the next tap covers the rest.
    private func toggle(_ context: MusicContext, for songs: [Song]) {
        let own = songs.filter { suggestions.contexts(for: $0).contains(context) }
        if own.isEmpty {
            tagging.toggle(context, for: songs)
        } else if tagging.add(context, to: own) {
            suggestions.settle(context, for: songs)
        }
    }

    private func accept(_ additions: [SongTagging.Change]) {
        guard tagging.add(additions) else { return }
        suggestions.settle(additions.map(\.song))
        AccessibilityNotification.Announcement("Suggestions added").post()
    }

    private func panel(_ chosen: [Song], animation: Animation?) -> some View {
        let additions = suggestions.additions(for: chosen)
        let suggested = additions.reduce(into: [MusicContext: Int]()) { counts, addition in
            for context in addition.contexts { counts[context, default: 0] += 1 }
        }
        let chips = ContextChips(songs: chosen, suggested: suggested, opacity: 0.78) { toggle($0, for: chosen) }
        return VStack(spacing: Space.m) {
            ViewThatFits(in: .vertical) {
                chips
                ScrollView { chips }
            }
            .frame(maxHeight: typeSize.isAccessibilitySize ? 260 : 420)
            .fixedSize(horizontal: false, vertical: true)
            if !additions.isEmpty {
                AcceptButton(count: additions.count) { withAnimation(animation) { accept(additions) } }
                    .disabled(audio.isImporting)
            }
        }
        .padding(Space.l)
        .surface(\.tone, in: RoundedRectangle(cornerRadius: Radius.panel))
        .environment(\.surface, .glass)
        .frame(maxWidth: 600)
        .padding(Space.gutter)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { panelHeight = $0 }
        .ignoresSafeArea(edges: .bottom)
    }
}

private struct AcceptButton: View {
    let count: Int
    let action: () -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.s) {
                Icon(.suggest, size: 20)
                Text("Accept").type(.label)
            }
            .foregroundStyle(palette.ground)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(palette.ink, in: RoundedRectangle(cornerRadius: Radius.control))
        }
        .buttonStyle(PlayerButtonStyle(haptic: true))
        .accessibilityLabel(count == 1 ? "Accept suggestions for 1 song" : "Accept suggestions for \(count) songs")
        .accessibilityIdentifier("acceptSuggestions")
    }
}

/// Closed, a song and its artist. Open, every context it could belong to.
struct SongContextCard: View {
    let song: Song
    let isOpen: Bool
    /// Set while choosing several songs; the chevron becomes a tick.
    let isSelected: Bool?
    var suggested: [MusicContext] = []
    let onTap: () -> Void
    let onToggle: (MusicContext) -> Void
    @Environment(\.palette) private var palette

    private var spokenState: String {
        let state = isSelected == nil ? (isOpen ? "Expanded" : "Collapsed") : ""
        guard !suggested.isEmpty else { return state }
        let names = "Suggested: " + suggested.map(\.displayName).joined(separator: ", ")
        return state.isEmpty ? names : "\(state), \(names)"
    }

    var body: some View {
        VStack(spacing: Space.l) {
            Button(action: onTap) {
                HStack(spacing: Space.m) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(song.title).type(.heading)
                        Text(song.artist ?? "Unknown artist").type(.sub).modifier(SubInk())
                        if !suggested.isEmpty && (!isOpen || isSelected != nil) {
                            HStack(spacing: Space.s) {
                                Icon(.suggest, size: 16)
                                ForEach(suggested, id: \.self) { ContextIcon(context: $0, size: 24) }
                            }
                            .padding(.top, Space.xs)
                        }
                    }
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    if let isSelected {
                        Tick(isOn: isSelected)
                    } else {
                        Icon(isOpen ? .up : .down, size: 20)
                    }
                }
            }
            .buttonStyle(PlayerButtonStyle())
            .accessibilityElement(children: .combine)
            .accessibilityValue(spokenState)
            .accessibilityAddTraits(isSelected == true ? .isSelected : [])
            if isOpen && isSelected == nil {
                ContextChips(songs: [song], suggested: Dictionary(suggested.map { ($0, 1) }, uniquingKeysWith: +),
                             onToggle: onToggle)
            }
        }
        .padding(Space.margin)
        .surface(in: RoundedRectangle(cornerRadius: Radius.card))
    }
}

struct Tick: View {
    let isOn: Bool
    var size: CGFloat = 28
    var rest: KeyPath<Palette, Color> = \.ground
    @Environment(\.palette) private var palette

    var body: some View {
        Circle().fill(isOn ? palette.ink : palette[keyPath: rest])
            .frame(width: size, height: size)
            .overlay { if isOn { Icon(.check, size: size > 28 ? 22 : 16).foregroundStyle(palette.ground) } }
            .accessibilityHidden(true)
    }
}

/// Every context, three across, always in the same order. Dotted means only some songs have it,
/// a spark that it is suggested.
struct ContextChips: View {
    let songs: [Song]
    /// How many of the songs each context is suggested for.
    var suggested: [MusicContext: Int] = [:]
    var opacity = 1.0
    let onToggle: (MusicContext) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let columns = typeSize >= .accessibility3 ? 1 : (typeSize >= .xxLarge ? 2 : 3)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.s), count: columns), spacing: Space.s) {
            ForEach(MusicContext.allCases, id: \.self) { context in
                let coverage = SongTagging.coverage(of: context, in: songs)
                Button { onToggle(context) } label: { chip(context, coverage) }
                    .buttonStyle(PlayerButtonStyle())
                    .sensoryFeedback(.selection, trigger: coverage)
                    .accessibilityLabel(context.displayName)
                    .accessibilityValue(spokenState(coverage, suggested: suggested[context] ?? 0))
                    .accessibilityAddTraits(.isToggle)
                    .accessibilityIdentifier("chip.\(context.storageKey)")
            }
        }
    }

    private func chip(_ context: MusicContext, _ coverage: SongTagging.Coverage) -> some View {
        ChipLabel(title: context.displayName, coverage: coverage, isSuggested: suggested[context] != nil, opacity: opacity)
    }

    private func spokenState(_ coverage: SongTagging.Coverage, suggested: Int) -> String {
        let state = coverage == .all ? "On" : (coverage == .none ? "Off" : "On for some songs")
        guard suggested > 0 else { return state }
        guard songs.count > 1 else { return "\(state), suggested" }
        return "\(state), suggested for \(suggested) \(suggested == 1 ? "song" : "songs")"
    }
}

private struct ChipLabel: View {
    let title: String
    let coverage: SongTagging.Coverage
    let isSuggested: Bool
    let opacity: Double
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: Space.xs) {
            if isSuggested { Icon(.suggest, size: 16) }
            Text(title).type(coverage == .none && !isSuggested ? .chip : .chipOn)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(coverage == .all ? palette.ground : palette.ink)
        .padding(.horizontal, Space.xs)
        .frame(maxWidth: .infinity, minHeight: Size.hit)
        .background {
            Capsule().fill(coverage == .all ? palette.ink : palette.ground.opacity(coverage == .none && !isSuggested ? opacity : 1))
            if coverage == .some { Dots().fill(palette.ink.opacity(0.34)).clipShape(Capsule()) }
        }
    }

    private struct Dots: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                for x in stride(from: rect.minX + 1.4, to: rect.maxX, by: 5) {
                    for y in stride(from: rect.minY + 1.4, to: rect.maxY, by: 5) {
                        path.addEllipse(in: CGRect(x: x, y: y, width: 2.2, height: 2.2))
                    }
                }
            }
        }
    }
}
