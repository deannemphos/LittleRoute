import SwiftUI
import TipKit
import os

/// One short tip at a time, beside the control it is about. Tips sit in the layout, so they never block a tap or a drag.
enum Walkthrough {
    enum PlayerTip { case locate, map, hold }

    static let replayKey = "replayWalkthrough"
    static let isEnabled = runs(testing: PlaybackCoordinator.isTesting, arguments: ProcessInfo.processInfo.arguments)

    static func runs(testing: Bool, arguments: [String]) -> Bool {
        !testing || arguments.contains("--tips")
    }

    static func playerTip(located: Bool, canLocate: Bool, locked: Bool) -> PlayerTip? {
        guard located else { return canLocate ? .locate : nil }
        return locked ? .hold : .map
    }

    /// TipKit can only forget its tips before `configure`, so a replay waits for the next launch.
    static func start() {
        guard isEnabled else { return }
        if PlaybackCoordinator.isTesting || UserDefaults.standard.bool(forKey: replayKey) {
            do {
                try Tips.resetDatastore()
                UserDefaults.standard.removeObject(forKey: replayKey)
            } catch {
                Log.walkthrough.error("Tips could not be reset: \(error.localizedDescription, privacy: .public)")
            }
        }
        do {
            try Tips.configure([.displayFrequency(.immediate)])
        } catch {
            Log.walkthrough.error("Tips could not start: \(error.localizedDescription, privacy: .public)")
        }
    }

    static func playedByHand() {
        guard isEnabled, UserDefaults.standard.bool(forKey: "adaptationEnabled") else { return }
        HoldTip.playedByHand = true
    }

    static func unlocked() {
        guard isEnabled, HoldTip.playedByHand else { return }
        HoldTip.playedByHand = false
        HoldTip().invalidate(reason: .actionPerformed)
    }

    static func performed(_ tip: some Tip) {
        guard isEnabled else { return }
        tip.invalidate(reason: .actionPerformed)
    }
}

struct LocateTip: Tip {
    var title: Text { Text("Music that follows you") }
    var message: Text? { Text("Tap the pin to use your location.") }
    var image: Image? { Image("icon-locate") }
    var options: [any TipOption] { Tips.MaxDisplayCount(5) }
}

struct MapTip: Tip {
    var title: Text { Text("Open the map") }
    var message: Text? { Text("Tap the disc to see the places around you.") }
    var image: Image? { Image("icon-locate") }
    var options: [any TipOption] { Tips.MaxDisplayCount(5) }
}

struct HoldTip: Tip {
    @Parameter static var playedByHand: Bool = false

    var title: Text { Text("Staying with your pick") }
    var message: Text? { Text("The music no longer follows the place.") }
    var image: Image? { Image("icon-play") }
    var rules: [Rule] {
        #Rule(Self.$playedByHand) { $0 == true }
    }
    var actions: [Action] {
        Action(id: "follow", title: "Follow the place") {
            UserDefaults.standard.set(false, forKey: "contextLocked")
        }
    }
}

struct DragTip: Tip {
    var title: Text { Text("Give a song a place") }
    var message: Text? {
        Text("Hold it, then drag it to a bubble.").accessibilityLabel("Use the Add to action on a song.")
    }
    var image: Image? { Image("icon-contexts") }
    var options: [any TipOption] { Tips.MaxDisplayCount(5) }
}

struct BubbleTip: Tip {
    var title: Text { Text("Look inside a bubble") }
    var message: Text? { Text("Tap one to see its songs.") }
    var image: Image? { Image("icon-contexts") }
    var options: [any TipOption] { Tips.MaxDisplayCount(5) }
}

struct RemoveTip: Tip {
    var title: Text { Text("Take a song out") }
    var message: Text? {
        Text("Double-tap it, then tap the cross.").accessibilityLabel("Use the Remove action on a song.")
    }
    var image: Image? { Image("icon-close") }
    var options: [any TipOption] { Tips.MaxDisplayCount(5) }
}

struct LibraryTips: View {
    @State private var tips = TipGroup(.ordered) {
        DragTip()
        BubbleTip()
    }

    var body: some View {
        VStack(spacing: 0) {
            if let tip = tips.currentTip as? DragTip {
                TipCard(tip: tip)
            } else if let tip = tips.currentTip as? BubbleTip {
                TipCard(tip: tip)
            }
        }
    }
}

struct TipCard<Content: Tip>: View {
    let tip: Content
    var gap = Space.s
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TipView(tip)
            .tipViewStyle(RouteTipStyle(gap: gap))
            .tipBackground(Color.clear)
            .tipCornerRadius(Radius.card)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .transaction { if reduceMotion { $0.animation = nil } }
    }
}

private struct RouteTipStyle: TipViewStyle {
    /// Inside the style, so a closed tip leaves no space behind.
    let gap: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        RouteTip(configuration: configuration).padding(.bottom, gap)
    }
}

private struct RouteTip: View {
    let configuration: RouteTipStyle.Configuration
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(alignment: .top, spacing: Space.m) {
            if let image = configuration.image, !typeSize.isAccessibilitySize {
                image.renderingMode(.template).resizable()
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 0) {
                if let title = configuration.title {
                    title.type(.label).accessibilityAddTraits(.isHeader)
                }
                if let message = configuration.message {
                    message.type(.sub).modifier(SubInk())
                }
                ForEach(configuration.actions) { action in
                    Button(action: action.handler) {
                        action.label().type(.label)
                            .foregroundStyle(palette.ground)
                            .padding(.horizontal, Space.margin)
                            .frame(minHeight: Size.hit)
                            .background(palette.ink, in: Capsule())
                    }
                    .buttonStyle(PlayerButtonStyle())
                    .padding(.top, Space.s)
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, Space.m)
            IconButton(icon: .close, label: "Close tip") { configuration.tip.invalidate(reason: .tipClosed) }
                .padding(.top, -Space.m)
        }
        .padding(.top, Space.m)
        .padding(.leading, Space.l)
        .foregroundStyle(palette.ink)
        .background(palette.tone, in: RoundedRectangle(cornerRadius: Radius.card))
    }
}
