import SwiftUI

/// Import progress drawn as the record: the ring fills clockwise and the playhead rides its edge.
struct ImportDisc: View {
    let session: ImportSession
    var size: CGFloat = Size.record
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let unit = size / Size.record
        let ring = 19 * unit
        ZStack {
            Circle().inset(by: ring / 2).stroke(palette.shade, lineWidth: ring)
            Circle().inset(by: ring / 2).trim(from: 0, to: session.progress)
                .stroke(palette.ink, lineWidth: ring)
                .rotationEffect(.degrees(-90))
            Rectangle().fill(palette.accent)
                .frame(width: (size < 100 ? 14 : 6) * unit, height: (size < 100 ? 20 : 31) * unit)
                .frame(height: size, alignment: .top)
                .offset(y: size < 100 ? 0 : -6 * unit)
                .rotationEffect(.degrees(session.progress * 360))
            if let last = session.added.last {
                Cover(songName: last.name, fileName: last.fileName, isImported: true,
                      size: size * Size.map / Size.record)
            } else {
                Circle().fill(palette.ground).frame(width: 24 * unit, height: 24 * unit)
            }
        }
        .frame(width: size, height: size)
        .animation(reduceMotion ? nil : .linear(duration: 0.4), value: session.progress)
        .accessibilityElement()
        .accessibilityLabel("Adding music")
        .accessibilityValue(session.progress.formatted(.percent.precision(.fractionLength(0))))
    }
}

/// "5/14", the total lighter than the count.
struct Tally: View {
    let session: ImportSession
    let style: TypeStyle
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 0) {
            Text("\(session.done)").type(style)
            Text("/\(session.total)").type(style, weight: .light).foregroundStyle(palette.sub)
        }
        .accessibilityElement()
        .accessibilityLabel("\(session.done) of \(session.total) processed")
    }
}

/// Progress above the song list, for a library already in use. Finished, it waits to be opened.
struct ImportBar: View {
    let session: ImportSession
    let onStop: () -> Void
    let onOpen: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            if session.isFinished {
                Button(action: onOpen) {
                    HStack(spacing: Space.m) {
                        Tick(isOn: true, size: Size.hit)
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: Space.m) { outcome }
                            VStack(alignment: .leading, spacing: 0) { outcome }
                        }
                        Spacer(minLength: 0)
                    }
                }
                .buttonStyle(PlayerButtonStyle())
                .accessibilityIdentifier("importResults")
            } else {
                HStack(spacing: Space.m) {
                    ImportDisc(session: session, size: Size.hit)
                    Tally(session: session, style: .label)
                    Spacer(minLength: 0)
                }
            }
            IconButton(icon: .close, label: session.isFinished ? "Dismiss" : "Stop adding",
                       action: session.isFinished ? onDismiss : onStop)
        }
        .padding(Space.s)
        .surface(in: RoundedRectangle(cornerRadius: Size.hit / 2 + Space.s))
        .padding(.horizontal, Space.margin)
        .padding(.top, Space.s)
    }

    @ViewBuilder
    private var outcome: some View {
        Text("\(session.added.count) added").type(.label)
        if !session.issues.isEmpty {
            Text("\(session.issues.count) left out").type(.sub).modifier(SubInk())
        }
    }
}
