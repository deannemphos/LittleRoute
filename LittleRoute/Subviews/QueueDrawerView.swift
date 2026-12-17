//
//  QueueDrawerView.swift
//  LittleRoute
//
//  Thin chrome tab pinned to the left edge that slides open when
//  swiped right, revealing the current song queue.
//

import SwiftUI
// for persistentModelID, which the rows below are identified by
import SwiftData

struct QueueDrawerView: View {
    // Plain reference, no wrapper -- the drawer's dependency on the manager is
    // songQueue and currentSong, and @Observable narrows it to exactly those.
    let audioManager: AudioPlayerManager

    @Binding var isOpen: Bool
    @GestureState private var dragOffset: CGFloat = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var focusedControl: DrawerControl?

    private enum DrawerControl: Hashable {
        case tab, close
    }

    private var drawerAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85)
    }

    @AppStorage(AppTheme.storageKey) private var themeRaw = AppTheme.defaultTheme.rawValue
    private var theme: AppTheme { AppTheme.current(from: themeRaw) }

    // The drawer was a flat 370pt (280 before that), which is wider than an
    // iPhone SE's entire screen. The ZStack sized itself to the drawer rather
    // than to the phone and then centred, so on anything narrow the grab tab sat
    // off the left edge and there was no strip of app left to tap to dismiss.
    // Cap it against what the container actually offers instead.
    private static let preferredDrawerWidth: CGFloat = 370.0
    private static let uncoveredScreen: CGFloat = 44.0

    private func drawerWidth(in availableWidth: CGFloat) -> CGFloat {
        min(
            Self.preferredDrawerWidth,
            max(0, availableWidth - Self.uncoveredScreen)
        )
    }

    // The tab has to keep up with its own chevron...
    @ScaledMetric(relativeTo: .body) private var scaledTabWidth: CGFloat = 20.0
    @ScaledMetric(relativeTo: .body) private var scaledTabHeight: CGFloat = 110.0
    // ...but only so far. It's a sliver on the screen edge, not something that
    // gets easier to grab by eating a third of the width.
    private var tabWidth: CGFloat { min(scaledTabWidth, 34.0) }
    private var tabHeight: CGFloat { min(scaledTabHeight, 160.0) }

    // Current x-offset of the drawer's leading edge
    private func baseOffset(width: CGFloat) -> CGFloat { isOpen ? 0.0 : -width }
    private func currentOffset(width: CGFloat) -> CGFloat {
        min(0.0, max(-width, baseOffset(width: width) + dragOffset))
    }

    var body: some View {
        GeometryReader { proxy in
            let width = drawerWidth(in: proxy.size.width)

            ZStack(alignment: .leading) {
                // Dim the rest of the screen when open
                if isOpen {
                    Color.black.opacity(0.35)
                        .ignoresSafeArea()
                        .onTapGesture { setDrawerOpen(false) }
                        // a full-screen unlabelled tap target is nothing but a trap in the
                        // rotor; the grab tab stays on screen while open and closes it too
                        .accessibilityHidden(true)
                }

                HStack(spacing: 0) {
                    Group {
                        // Remove closed rows altogether so offscreen buttons cannot
                        // receive keyboard focus or VoiceOver navigation.
                        if isOpen || dragOffset > 0 {
                            drawerContent
                        } else {
                            Color.clear
                        }
                    }
                    .frame(width: width)
                    .accessibilityHidden(!isOpen)
                    .allowsHitTesting(isOpen)
                    .disabled(!isOpen)

                    // Thin chrome grab tab, always visible at the left edge
                    grabTab
                }
                .offset(x: currentOffset(width: width))
                .gesture(
                    DragGesture(minimumDistance: 10)
                        .updating($dragOffset) { value, state, _ in
                            state = value.translation.width
                        }
                        .onEnded { value in
                            if value.translation.width > 60 { setDrawerOpen(true) }
                            else if value.translation.width < -60 { setDrawerOpen(false) }
                        }
                )
            }
            // pin to the leading edge rather than letting the ZStack centre
            // itself — that centring is what put the tab off screen on an SE
            .frame(width: proxy.size.width, alignment: .leading)
        }
        .animation(drawerAnimation, value: isOpen)
        .sensoryFeedback(.selection, trigger: isOpen)
        .zIndex(isOpen ? 1 : 0)
        .accessibilityAction(.escape) { setDrawerOpen(false) }
        .onChange(of: isOpen) { _, open in
            focusedControl = open ? .close : .tab
        }
    }

    private var grabTab: some View {
        Button {
            setDrawerOpen(!isOpen)
        } label: {
            RoundedRectangle(cornerRadius: 8)
                .fill(tabFill)
                .frame(width: tabWidth, height: tabHeight)
                .overlay(alignment: .leading) {
                    if theme == .rally {
                        Rectangle().fill(Rally.livery(startPoint: .top, endPoint: .bottom))
                            .frame(width: 4)
                            .padding(.vertical, 10)
                            .padding(.leading, 3)
                    }
                }
                .overlay(
                    Image(systemName: "chevron.compact.right")
                        .themedFont(.drawerGlyph, theme: theme)
                        .foregroundStyle(tabGlyph)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                )
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(tabRim, lineWidth: theme == .rally ? 2.5 : 1))
                .background {
                    if theme == .rally {
                        RoundedRectangle(cornerRadius: 8).fill(Rally.marigold).offset(x: 2, y: 3)
                    }
                }
                .shadow(color: theme == .y2k ? .black.opacity(0.25) : .clear, radius: 3, x: 2)
                .frame(width: 44, height: max(44, tabHeight), alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Song queue")
        .accessibilityValue(isOpen ? "Open" : "Closed")
        .accessibilityHint(isOpen ? "Closes the queue drawer." : "Opens the queue drawer.")
        .accessibilityFocused($focusedControl, equals: .tab)
    }

    private func setDrawerOpen(_ open: Bool) {
        withAnimation(drawerAnimation) { isOpen = open }
    }

    private var drawerContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(headerTitle)
                    .themedFont(.sectionHeader, theme: theme)
                    .foregroundStyle(headerStyle)
                    .shadow(color: theme == .y2k ? .white.opacity(0.8) : .clear, radius: 1, y: 1)
                    .accessibilityLabel("Up next")
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button {
                    setDrawerOpen(false)
                } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(rowText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close queue")
                .accessibilityFocused($focusedControl, equals: .close)
            }
            .padding(.leading)
            .padding(.trailing, 4)
            .padding(.vertical, 8)

            ScrollView {
                LazyVStack(spacing: 8) {
                    // by model ID rather than songName: the store answers "which
                    // row is this", and the name is only a field that happens to
                    // be unique since LR-16
                    ForEach(audioManager.songQueue, id: \.persistentModelID) { song in
                        queueRow(song)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
        .frame(maxHeight: .infinity)
        .background(
            ZStack {
                switch theme {
                case .rally:
                    RallyPaper()
                case .y2k:
                    Y2K.backgroundGradient.opacity(0.95)
                    LinearGradient(colors: [.white.opacity(0.4), .clear], startPoint: .top, endPoint: .center)
                case .minimal, .sapphire:
                    Color(.systemBackground)
                }
            }
            .ignoresSafeArea(edges: .vertical)
        )
        .overlay(alignment: .trailing) { drawerEdge }
        .accessibilityAddTraits(.isModal)
    }

    private func queueRow(_ song: Song) -> some View {
        let isCurrent = audioManager.currentSong?.persistentModelID == song.persistentModelID
        let artist = song.artist ?? "Unknown Artist"
        // the speaker glyph is the only thing marking the playing row, and on its own
        // it reads as its symbol name — fold that state into the row's spoken label
        let spokenLabel = isCurrent ? "Now playing. \(song.title), \(artist)" : "\(song.title), \(artist)"
        return Button {
            audioManager.play(song: song)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title)
                        .themedFont(.rowTitle, theme: theme)
                        .foregroundStyle(isCurrent ? AnyShapeStyle(rowHighlightText) : AnyShapeStyle(rowText))
                        .lineLimit(1)
                    Text(song.artist ?? "Unknown Artist")
                        .themedFont(.rowSubtitle, theme: theme)
                        .foregroundStyle(isCurrent ? AnyShapeStyle(rowHighlightText.opacity(0.85)) : AnyShapeStyle(rowText.opacity(0.7)))
                        .lineLimit(1)
                }
                Spacer()
                if isCurrent {
                    Group {
                        if theme == .rally {
                            RallyStar().fill(Rally.rosso)
                                .overlay(RallyStar().stroke(Rally.printInk, lineWidth: 1.5))
                                .frame(width: 18, height: 18)
                        } else {
                            Image(systemName: "speaker.wave.2.fill")
                                .foregroundStyle(rowHighlightText)
                        }
                    }
                    .accessibilityHidden(true) // said by the row's label instead
                }
            }
            .padding(10)
            .frame(minHeight: 44)
            .modifier(QueueRowBackground(theme: theme, isCurrent: isCurrent))
        }
        .accessibilityLabel(spokenLabel)
        .accessibilityHint("Plays this song.")
    }

    private var tabFill: AnyShapeStyle {
        switch theme {
        case .rally: AnyShapeStyle(Rally.card)
        case .y2k: AnyShapeStyle(Y2K.chromeGradient)
        case .minimal, .sapphire: AnyShapeStyle(Color(.secondarySystemBackground))
        }
    }

    private var tabGlyph: Color {
        switch theme {
        case .rally: Rally.ink
        case .y2k: Y2K.chromeDark
        case .minimal, .sapphire: .secondary
        }
    }

    private var tabRim: Color {
        switch theme {
        case .rally: Rally.ink
        case .y2k: .white.opacity(0.7)
        case .minimal, .sapphire: Color(.separator)
        }
    }

    private var headerTitle: String {
        switch theme {
        case .rally: "★ UP NEXT"
        case .y2k: "☆ UP NEXT ☆"
        case .minimal, .sapphire: "Up Next"
        }
    }

    private var headerStyle: AnyShapeStyle {
        switch theme {
        case .rally: AnyShapeStyle(Rally.accentText)
        case .y2k: AnyShapeStyle(LinearGradient(colors: [Y2K.pink, Y2K.purple], startPoint: .leading, endPoint: .trailing))
        case .minimal, .sapphire: AnyShapeStyle(Color.primary)
        }
    }

    @ViewBuilder
    private var drawerEdge: some View {
        switch theme {
        case .rally:
            HStack(spacing: 0) {
                Rectangle().fill(Rally.livery(startPoint: .top, endPoint: .bottom)).frame(width: 5)
                Rectangle().fill(Rally.ink).frame(width: 3)
            }
            .ignoresSafeArea(edges: .vertical)
        case .y2k:
            Rectangle().fill(Y2K.chromeGradient).frame(width: 3)
        case .minimal, .sapphire:
            Rectangle().fill(Color(.separator)).frame(width: 1)
        }
    }

    private var rowText: Color {
        switch theme {
        case .rally: Rally.ink
        case .y2k: Y2K.chromeDark
        case .minimal, .sapphire: .primary
        }
    }

    private var rowHighlightText: Color {
        switch theme {
        case .rally: Rally.decalNavy
        case .y2k: .white
        case .minimal, .sapphire: Color(.systemBackground)
        }
    }
}

private struct QueueRowBackground: ViewModifier {
    let theme: AppTheme
    let isCurrent: Bool

    func body(content: Content) -> some View {
        if theme == .rally {
            content.rallyMisprint(RoundedRectangle(cornerRadius: 10),
                                  fill: isCurrent ? Rally.marigold : Rally.card,
                                  outline: 2, registration: isCurrent ? 1 : 0)
        } else {
            content
                .background(
                    Capsule()
                        .fill(
                            isCurrent
                            ? (theme == .y2k
                               ? AnyShapeStyle(LinearGradient(colors: [Y2K.pink, Y2K.purple], startPoint: .leading, endPoint: .trailing))
                               : AnyShapeStyle(Color.primary))
                            : (theme == .y2k
                               ? AnyShapeStyle(.white.opacity(0.55))
                               : AnyShapeStyle(Color(.secondarySystemBackground)))
                        )
                )
                .overlay(Capsule().strokeBorder(theme == .y2k ? Color.white.opacity(0.8) : .clear, lineWidth: 1))
        }
    }
}
