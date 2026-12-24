import Accessibility
import SwiftUI
import UIKit

/// A scrolling list of songs that people reorder by the grip at the end of each row.
/// The rest of a row stays free for tapping, scrolling and the long-press menu.
struct ReorderableSongs<Top: View, Row: View>: View {
    let songs: [Song]
    /// The second song is the one it now follows, or nil at the front.
    let onMove: (Song, Song?) -> Void
    @ViewBuilder let top: Top
    @ViewBuilder let row: (Song) -> Row
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drag: RowDrag? = nil
    @State private var position = ScrollPosition(edge: .top)
    @State private var tracker = DragTracker()

    var body: some View {
        let shown = drag?.arrange(songs) ?? songs
        ScrollView {
            LazyVStack(spacing: 0) {
                top
                ForEach(shown) { song in line(song, in: shown) }
            }
            .padding(.horizontal, Space.margin)
            .padding(.vertical, Space.s)
        }
        .scrollPosition($position)
        .onScrollGeometryChange(for: ScrollBounds.self) { geometry in
            ScrollBounds(offset: geometry.contentOffset.y,
                         limit: geometry.contentSize.height + geometry.contentInsets.bottom - geometry.containerSize.height)
        } action: { _, bounds in
            tracker.scroll = bounds
            follow()
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { tracker.frame = $0 }
        .scrollIndicators(.hidden)
        .fadesAtEdges()
        .sensoryFeedback(.selection, trigger: drag?.order)
        .onChange(of: songs.map(\.listeningID)) { _, ids in
            if let drag, !ids.contains(drag.id) { self.drag = nil }
        }
        .task(id: drag?.id) {
            while drag != nil {
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                scrollAtEdges()
            }
        }
    }

    private func line(_ song: Song, in shown: [Song]) -> some View {
        let id = song.listeningID
        let isHeld = drag?.id == id
        let index = shown.firstIndex { $0.listeningID == id } ?? 0
        return HStack(spacing: 0) {
            row(song)
                .accessibilityActions {
                    if index > 0 {
                        Button("Move up") { move(song, after: index > 1 ? shown[index - 2] : nil, to: index - 1) }
                    }
                    if index + 1 < shown.count {
                        Button("Move down") { move(song, after: shown[index + 1], to: index + 1) }
                    }
                }
            Icon(.grip, size: 20)
                .foregroundStyle(palette.sub)
                .frame(width: Size.hit, height: Size.hit)
                .contentShape(Rectangle())
                .gesture(GripDrag(onBegin: { lift(id, at: $0) }, onMove: { follow($0) }, onEnd: { drop(song, moves: $0) }))
                .padding(.trailing, -Space.gutter)
                .accessibilityHidden(true)
        }
        .background(isHeld ? palette.ground : .clear)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tracker.heights[id] = $0 }
        .scaleEffect(isHeld && !reduceMotion ? 1.03 : 1)
        .offset(y: isHeld ? drag?.offset ?? 0 : 0)
        .transaction { if isHeld { $0.animation = nil } }
        .zIndex(isHeld ? 1 : 0)
    }

    // MARK: Dragging

    private func lift(_ id: String, at y: CGFloat) {
        tracker.finger = y
        drag = RowDrag(id: id, order: songs.map(\.listeningID), at: y + tracker.scroll.offset)
    }

    private func follow(_ y: CGFloat? = nil) {
        if let y { tracker.finger = y }
        guard let drag else { return }
        var next = drag
        next.follow(tracker.finger + tracker.scroll.offset) { tracker.heights[$0] ?? 60 }
        if next.order == drag.order {
            self.drag = next
        } else {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { self.drag = next }
        }
    }

    private func drop(_ song: Song, moves: Bool) {
        guard let drag else { return }
        let arranged = drag.arrange(songs)
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
            if moves, arranged.map(\.listeningID) != songs.map(\.listeningID),
               let index = arranged.firstIndex(where: { $0.listeningID == song.listeningID }) {
                onMove(song, index > 0 ? arranged[index - 1] : nil)
            }
            self.drag = nil
        }
    }

    private func scrollAtEdges() {
        guard drag != nil else { return }
        let edge: CGFloat = 60
        let above = min(edge, max(0, tracker.frame.minY + edge - tracker.finger))
        let below = min(edge, max(0, tracker.finger - tracker.frame.maxY + edge))
        let target = min(max(0, tracker.scroll.limit), max(0, tracker.scroll.offset + (below - above) / 6))
        if abs(target - tracker.scroll.offset) > 0.5 { position.scrollTo(y: target) }
    }

    private func move(_ song: Song, after previous: Song?, to index: Int) {
        let count = songs.count
        withAnimation(reduceMotion ? nil : .snappy) { onMove(song, previous) }
        AccessibilityNotification.Announcement(AttributedString("\(index + 1) of \(count)")).post()
    }
}

enum DragGrip {
    /// The room a grip takes beside its row. It hangs into the margin like the buttons above it.
    static let width = Size.hit - Space.gutter
}

private struct ScrollBounds: Equatable {
    var offset: CGFloat = 0
    var limit: CGFloat = 0
}

/// Measurements that a drag reads. Changing them redraws nothing.
@MainActor
private final class DragTracker {
    var finger: CGFloat = 0
    var scroll = ScrollBounds()
    var frame = CGRect.zero
    var heights: [String: CGFloat] = [:]
}

/// Starts at once, so the list does not scroll under a held grip. Reports the finger's global height.
private struct GripDrag: UIGestureRecognizerRepresentable {
    let onBegin: (CGFloat) -> Void
    let onMove: (CGFloat) -> Void
    let onEnd: (Bool) -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = 0
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        let y = context.converter.location(in: .global).y
        switch recognizer.state {
        case .began: onBegin(y)
        case .changed: onMove(y)
        case .ended: onEnd(true)
        case .cancelled, .failed: onEnd(false)
        default: break
        }
    }
}
