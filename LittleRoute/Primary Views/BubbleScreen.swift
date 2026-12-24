import SwiftUI
import SwiftData

/// The inside of one bubble: its ground fills the screen and its songs float in it.
struct BubbleScreen: View {
    let context: MusicContext
    let songs: [Song]
    let playlistID: Playlist.ID?
    let tagging: SongTagging
    let actions: SongActions
    let onBack: () -> Void
    private let audio = AudioPlayerManager.shared
    @Query private var library: [Song]
    @State private var plays = 0
    @State private var marked: PersistentIdentifier?
    @State private var lastTap: (id: PersistentIdentifier, at: Date)?

    @Environment(\.dynamicTypeSize) private var typeSize

    private static let drift: [CGFloat] = [0, 14, -6, 10, -8, 4]

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(onBack: onBack) {
                if !songs.isEmpty {
                    IconButton(icon: .play, label: "Play \(context.displayName)", filled: true, action: play)
                        .disabled(audio.isImporting)
                        .padding(.trailing, Space.gutter)
                        .accessibilityIdentifier("playContext")
                }
            }
            ContextIcon(context: context, size: 72)
                .padding(.top, -Space.margin)
                .accessibilityElement()
                .accessibilityLabel(context.displayName)
                .accessibilityAddTraits(.isHeader)
            GeometryReader { proxy in
                let available = min(proxy.size.width, Size.content) - 2 * Space.s
                let width = typeSize.isAccessibilitySize ? available : min(120, (available - 12) / 3)
                ScrollView {
                    VStack(spacing: 0) {
                        if Walkthrough.isEnabled && !songs.isEmpty && !audio.isImporting {
                            TipCard(tip: RemoveTip(), gap: Space.xl)
                        }
                        LazyVStack(spacing: 26) {
                            ForEach(Array(rows.enumerated()), id: \.offset) { index, songs in
                                row(songs, index: index, width: width)
                            }
                        }
                    }
                    .frame(maxWidth: Size.content)
                    .padding(.horizontal, Space.s)
                    .padding(.top, Space.xl)
                    .padding(.bottom, 40)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }
                .scrollIndicators(.hidden)
                .fadesAtEdges()
            }
        }
        .screen(context.palette, swipesBack: false)
        .sensoryFeedback(.selection, trigger: marked)
        .sensoryFeedback(.selection, trigger: plays)
        .accessibilityAction(.escape, onBack)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bubbleScreen")
    }

    private func row(_ songs: [Song], index: Int, width: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 6) {
            ForEach(Array(songs.enumerated()), id: \.element.persistentModelID) { column, song in
                FloatingSong(song: song, context: context, isMarked: marked == song.persistentModelID,
                             onTap: { tap(song) }, onRemove: { remove(song) })
                    .songMenu(song, actions: actions, inside: (context: context, onRemove: { remove(song) }))
                    .frame(width: width)
                    .offset(y: Self.drift[(index * 3 + column) % 6])
            }
        }
    }

    /// Two, then three, then two. One at a time when the names need the width.
    private var rows: [[Song]] {
        guard !typeSize.isAccessibilitySize else { return songs.map { [$0] } }
        var rows: [[Song]] = []
        var rest = songs[...]
        while !rest.isEmpty {
            rows.append(Array(rest.prefix(rows.count.isMultiple(of: 2) ? 2 : 3)))
            rest = rest.dropFirst(rows.last?.count ?? 1)
        }
        return rows
    }

    private func play() {
        plays += 1
        ContextHold.play(context, from: playlistID, songs: library, audio: audio)
    }

    private func tap(_ song: Song) {
        let now = Date()
        let id = song.persistentModelID
        if let lastTap, lastTap.id == id, now.timeIntervalSince(lastTap.at) < 0.36 {
            marked = id
            self.lastTap = nil
        } else {
            lastTap = (id, now)
            if marked != id { marked = nil }
        }
    }

    private func remove(_ song: Song) {
        marked = nil
        Walkthrough.performed(RemoveTip())
        tagging.remove(context, from: [song])
    }
}

private struct FloatingSong: View {
    let song: Song
    let context: MusicContext
    let isMarked: Bool
    let onTap: () -> Void
    let onRemove: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Cover(song: song, size: 76)
                .overlay {
                    if isMarked {
                        Circle().fill(Color.remove).blendMode(.multiply)
                        Circle().fill(Color.remove.opacity(0.72))
                    }
                }
                .padding(.bottom, Space.s)
            Text(song.title).type(.label)
                .lineLimit(2)
                .padding(.horizontal, Space.s)
                .foregroundStyle(isMarked ? .white : context.palette.ink)
                .frame(maxWidth: isMarked ? .infinity : nil)
                .background(isMarked ? Color.remove : .clear, in: RoundedRectangle(cornerRadius: Space.margin))
            Text(song.artist ?? "Unknown artist").type(.caption).modifier(SubInk())
                .lineLimit(1)
                .padding(.horizontal, Space.s)
        }
        .multilineTextAlignment(.center)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Remove from \(context.displayName)", onRemove)
        .overlay(alignment: .topTrailing) {
            if isMarked {
                Button(action: onRemove) {
                    Image("icon-close").renderingMode(.template).resizable()
                        .frame(width: 16, height: 16)
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(Color.remove, in: Circle())
                }
                .buttonStyle(PlayerButtonStyle())
                .accessibilityLabel("Remove \(song.title)")
                .offset(x: -Space.s, y: -Space.m)
            }
        }
    }
}

/// Grows from the bubble that was tapped.
struct BubbleReveal: ViewModifier, Animatable {
    var progress: CGFloat
    let origin: CGPoint
    let radius: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content.clipShape(Reveal(origin: origin, radius: radius + progress * 1_100), style: FillStyle())
    }

    private struct Reveal: Shape {
        let origin: CGPoint
        let radius: CGFloat

        func path(in rect: CGRect) -> Path {
            Path(ellipseIn: CGRect(x: origin.x - radius, y: origin.y - radius, width: radius * 2, height: radius * 2))
        }
    }
}

extension AnyTransition {
    static func bubble(from origin: CGPoint, radius: CGFloat) -> AnyTransition {
        .modifier(active: BubbleReveal(progress: 0, origin: origin, radius: radius),
                  identity: BubbleReveal(progress: 1, origin: origin, radius: radius))
    }
}
