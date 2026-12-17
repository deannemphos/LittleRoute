//
//  TurntableView.swift
//  LittleRoute
//
//  The main screen's record player. The vinyl turns; the label in the middle
//  is the live zone map, which never rotates and stays north-up.
//

import SwiftUI

struct TurntableView: View {
    let audioManager: AudioPlayerManager
    let contextDetector: ContextDetector
    let diameter: CGFloat
    let theme: AppTheme
    let showsMap: Bool
    let locationHandler: LocationHandler
    let labelIcon: String
    let labelStatus: String
    let queuePosition: Int?

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.effectsEnabled) private var effectsEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var burstCount = 0

    static let labelRatio: CGFloat = 0.56
    private var recordDiameter: CGFloat { diameter * 0.92 }
    private var labelDiameter: CGFloat { recordDiameter * Self.labelRatio }
    private var context: MusicContext { audioManager.currentContext }
    private var isPlaying: Bool { !audioManager.isPaused && audioManager.currentSong != nil }

    var body: some View {
        ZStack {
            platter
            vinyl
            sheen
            RecordLabel(contextDetector: contextDetector, theme: theme, diameter: labelDiameter,
                        showsMap: showsMap, locationHandler: locationHandler,
                        icon: labelIcon, status: labelStatus)
            StarBurst(trigger: burstCount, reach: diameter * 0.62)
            Tonearm(audioManager: audioManager, theme: theme, diameter: diameter)
            MapTag(theme: theme)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .offset(x: 6, y: 4)
        }
        .frame(width: diameter, height: diameter)
        .onChange(of: contextDetector.confirmedContext) { _, _ in
            guard effectsEnabled, !reduceMotion, scenePhase == .active else { return }
            burstCount += 1
        }
    }

    @ViewBuilder
    private var platter: some View {
        let ring = ContextRingView(context: context, diameter: diameter, color: context.tint(for: theme),
                                   isPlaying: isPlaying, theme: theme)
        if theme == .rally {
            ring.rallyMisprint(Circle(), fill: Color.clear, outline: 3)
        } else {
            ring.overlay(Circle().strokeBorder(theme.rim, lineWidth: theme.rimWidth))
                .shadow(color: theme.titleGlow, radius: 14)
        }
    }

    private var vinyl: some View {
        SpinningAlbumView(audioManager: audioManager, diameter: recordDiameter, holeRatio: Self.labelRatio,
                          grooveColor: theme == .rally ? Rally.printInk.opacity(0.28) : .white.opacity(0.18)) {
            FallbackDisc(theme: theme, diameter: recordDiameter, queuePosition: queuePosition)
        }
        .overlay(Circle().strokeBorder(theme == .rally ? Rally.printInk : .clear, lineWidth: 2))
    }

    private var sheen: some View {
        Annulus(holeRatio: Self.labelRatio)
            .fill(AngularGradient(stops: [
                .init(color: .white.opacity(0), location: 0.0),
                .init(color: .white.opacity(0.22), location: 0.08),
                .init(color: .white.opacity(0), location: 0.18),
                .init(color: .white.opacity(0), location: 0.5),
                .init(color: .white.opacity(0.16), location: 0.58),
                .init(color: .white.opacity(0), location: 0.68),
                .init(color: .white.opacity(0), location: 1.0)
            ], center: .center, angle: .degrees(-60)), style: FillStyle(eoFill: true))
            .frame(width: recordDiameter, height: recordDiameter)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct FallbackDisc: View {
    let theme: AppTheme
    let diameter: CGFloat
    let queuePosition: Int?

    var body: some View {
        switch theme {
        case .rally:
            ZStack {
                Rally.vinyl
                Canvas { context, size in
                    let colors = [Rally.rosso, Rally.cream, Rally.marigold, Rally.sky]
                    let band = size.width * 0.025
                    for (index, color) in colors.enumerated() {
                        let radius = size.width * 0.44 - CGFloat(index) * band
                        let ring = CGRect(x: size.width / 2 - radius, y: size.height / 2 - radius,
                                          width: radius * 2, height: radius * 2)
                        context.stroke(Path(ellipseIn: ring), with: .color(color), lineWidth: band)
                    }
                }
                if let queuePosition {
                    RallyPlate {
                        Text(queuePosition, format: .number)
                            .themedFont(.plate, theme: theme)
                            .lineLimit(1)
                            .minimumScaleFactor(0.4)
                    }
                    .frame(maxWidth: diameter * 0.2, maxHeight: diameter * 0.14)
                    .offset(y: -diameter * 0.335)
                }
            }
        case .y2k:
            AngularGradient(colors: [Y2K.cyan, Y2K.pink, Y2K.lime, Y2K.purple, Y2K.cyan], center: .center)
        case .minimal, .sapphire:
            Color(.secondarySystemBackground)
        }
    }
}

private struct RecordLabel: View {
    let contextDetector: ContextDetector
    let theme: AppTheme
    let diameter: CGFloat
    let showsMap: Bool
    let locationHandler: LocationHandler
    let icon: String
    let status: String

    var body: some View {
        let userLocation = showsMap ? locationHandler.currentLocation : nil
        ZStack {
            Circle().fill(theme.labelPaper)
            if showsMap {
                ZonePreview(contextDetector: contextDetector, theme: theme, userLocation: userLocation,
                            showsIcon: false)
                    .clipShape(Circle())
            } else {
                emptyLabel
            }
            if theme == .rally {
                Circle()
                    .strokeBorder(Rally.livery(startPoint: .top, endPoint: .bottom), lineWidth: 3)
                    .padding(4)
            }
            Circle().strokeBorder(theme == .rally ? Rally.printInk : theme.labelInk.opacity(0.3),
                                  lineWidth: theme == .rally ? 2.5 : 1)
            Spindle(theme: theme, size: max(10, diameter * (userLocation != nil ? 0.135 : 0.1)),
                    marksUser: userLocation != nil)
        }
        .frame(width: diameter, height: diameter)
        .accessibilityHidden(true)
    }

    private var emptyLabel: some View {
        VStack(spacing: 4) {
            Spacer(minLength: 0).frame(height: diameter * 0.14)
            plate
            Text(status)
                .themedFont(.chipLabel, theme: theme)
                .foregroundStyle(theme.labelInk)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.5)
                .frame(maxWidth: diameter * 0.72)
                .padding(.top, diameter * 0.12)
        }
        .frame(width: diameter, height: diameter)
    }

    @ViewBuilder
    private var plate: some View {
        if theme == .rally {
            RallyPlate {
                Image(systemName: icon)
                    .themedFont(.controlGlyph, theme: theme)
            }
        } else {
            Image(systemName: icon)
                .themedFont(.controlGlyph, theme: theme)
                .foregroundStyle(theme.labelInk)
        }
    }
}

private struct Spindle: View {
    let theme: AppTheme
    let size: CGFloat
    let marksUser: Bool

    var body: some View {
        ZStack {
            Circle().fill(marksUser ? Rally.rosso : (theme == .rally ? Rally.printInk : Color.gray))
            Circle().fill(Rally.cream).padding(size * 0.3)
            Circle().strokeBorder(Rally.printInk, lineWidth: 2)
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct Tonearm: View {
    let audioManager: AudioPlayerManager
    let theme: AppTheme
    let diameter: CGFloat

    private var isPlaying: Bool { !audioManager.isPaused && audioManager.currentSong != nil }
    private var progress: Double { audioManager.progress }

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.effectsEnabled) private var effectsEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isVisible = false

    private static let restAngle = -6.0
    private static let outerGrooveAngle = 5.0
    private static let labelEdgeAngle = 22.0

    private var angle: Double {
        guard isPlaying else { return Self.restAngle }
        guard !reduceMotion else { return Self.outerGrooveAngle }
        return Self.outerGrooveAngle + (Self.labelEdgeAngle - Self.outerGrooveAngle) * min(1, max(0, progress))
    }

    private var animates: Bool {
        effectsEnabled && isVisible && scenePhase == .active && !reduceMotion
    }

    private var ink: Color { theme == .rally ? Rally.printInk : theme.labelInk }
    private var head: Color { theme == .rally ? Rally.rosso : theme.accent }

    var body: some View {
        let width = diameter * 0.14
        let length = diameter * 0.6
        let height = width / 2 + length + width * 0.4
        Canvas { context, size in
            let pivot = CGPoint(x: size.width / 2, y: width / 2)
            let tip = CGPoint(x: pivot.x, y: pivot.y + length)
            var arm = Path()
            arm.move(to: pivot)
            arm.addLine(to: CGPoint(x: pivot.x, y: tip.y - width * 0.35))
            context.stroke(arm, with: .color(ink), style: StrokeStyle(lineWidth: width * 0.2, lineCap: .round))
            context.stroke(arm, with: .color(Rally.cream), style: StrokeStyle(lineWidth: width * 0.07, lineCap: .round))
            let shell = Path(roundedRect: CGRect(x: pivot.x - width * 0.2, y: tip.y - width * 0.4,
                                                 width: width * 0.4, height: width * 0.7),
                             cornerRadius: width * 0.08)
            context.fill(shell, with: .color(head))
            context.stroke(shell, with: .color(ink), lineWidth: 2)
            let base = Path(ellipseIn: CGRect(x: pivot.x - width / 2, y: pivot.y - width / 2,
                                              width: width, height: width))
            context.fill(base, with: .color(theme == .rally ? Rally.marigold : theme.surface))
            context.stroke(base, with: .color(ink), lineWidth: 2.5)
            context.fill(Path(ellipseIn: CGRect(x: pivot.x - width * 0.14, y: pivot.y - width * 0.14,
                                                width: width * 0.28, height: width * 0.28)),
                         with: .color(ink))
        }
        .frame(width: width, height: height)
        .rotationEffect(.degrees(angle), anchor: UnitPoint(x: 0.5, y: (width / 2) / height))
        .animation(animates ? .spring(response: 0.6, dampingFraction: 0.5) : nil, value: isPlaying)
        .animation(animates ? .linear(duration: 0.5) : nil, value: progress)
        .position(x: diameter, y: diameter * 0.04 - width / 2 + height / 2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
        .onScrollVisibilityChange(threshold: 0.1) { isVisible = $0 }
    }
}

private struct MapTag: View {
    let theme: AppTheme

    var body: some View {
        if theme == .rally {
            HStack(spacing: 3) {
                Text("MAP")
                Image(systemName: "arrow.right")
            }
            .themedFont(.chipLabel, theme: theme)
            .foregroundStyle(Rally.decalNavy)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .rallyMisprint(Capsule(), fill: Rally.marigold, outline: 2)
            .accessibilityHidden(true)
        } else {
            Image(systemName: "map.fill")
                .frame(width: 44, height: 44)
                .background(.regularMaterial, in: Circle())
                .accessibilityHidden(true)
        }
    }
}

private struct StarBurst: View {
    let trigger: Int
    let reach: CGFloat

    private struct Frame {
        var distance: CGFloat = 0
        var scale: CGFloat = 0.2
        var opacity: Double = 0
    }

    var body: some View {
        ZStack {
            ForEach(0..<10, id: \.self) { index in
                let angle = Double(index) / 10 * 2 * .pi
                RallyStar()
                    .fill(index.isMultiple(of: 2) ? Rally.marigold : Rally.cream)
                    .overlay(RallyStar().strokeBorder(Rally.printInk, lineWidth: 1.5))
                    .frame(width: 18, height: 18)
                    .keyframeAnimator(initialValue: Frame(), trigger: trigger) { star, frame in
                        star
                            .scaleEffect(frame.scale)
                            .offset(x: cos(angle) * frame.distance, y: sin(angle) * frame.distance)
                            .opacity(frame.opacity)
                    } keyframes: { _ in
                        KeyframeTrack(\.distance) {
                            LinearKeyframe(0, duration: 0)
                            SpringKeyframe(reach, duration: 0.7, spring: .bouncy)
                        }
                        KeyframeTrack(\.scale) {
                            LinearKeyframe(0.2, duration: 0)
                            SpringKeyframe(1.1, duration: 0.4, spring: .bouncy)
                            LinearKeyframe(0.6, duration: 0.5)
                        }
                        KeyframeTrack(\.opacity) {
                            LinearKeyframe(1, duration: 0.05)
                            LinearKeyframe(1, duration: 0.55)
                            LinearKeyframe(0, duration: 0.3)
                        }
                    }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
