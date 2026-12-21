import SwiftUI

/// The first import, one song at a time, in the same positions as the player.
struct ImportScreen: View {
    let session: ImportSession
    let onStop: () -> Void

    var body: some View {
        let last = session.added.last
        PlayerScreen(context: .all, pose: .carrying) {
            DiscFrame { ImportDisc(session: session, size: $0) }
        } deck: { height in
            NoteDeck(height: height) {
                VStack(spacing: 0) {
                    Text(last?.title ?? " ").type(.heading)
                    Text(last?.artist ?? " ").type(.sub).modifier(SubInk())
                }
                .lineLimit(1)
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                Tally(session: session, style: .display)
                    .minimumScaleFactor(0.5)
                    .padding(.bottom, Space.l)
            } square: {
                ActionSquare(icon: .close, label: "Stop adding", action: onStop)
            }
        }
    }
}
