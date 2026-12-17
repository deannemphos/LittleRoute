//
//  ContextRingView.swift
//  LittleRoute
//
//  The turntable's platter edge. Its colour tracks the active music context,
//  and its strobe dots turn while music plays.
//

import SwiftUI

struct ContextRingView: View {
    var context: MusicContext
    let diameter: CGFloat
    var color: Color
    let isPlaying: Bool
    var theme: AppTheme = .defaultTheme

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.effectsEnabled) private var effectsEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isVisible = false
    @State private var spinning = false

    private var shouldAnimate: Bool {
        effectsEnabled && isVisible && scenePhase == .active && !reduceMotion && isPlaying
    }

    private var edgeWidth: CGFloat { max(6, diameter * 0.04) }

    var body: some View {
        ZStack {
            Circle().fill(color)
            Circle()
                .stroke(theme == .rally ? Rally.printInk.opacity(0.6) : Color.white.opacity(0.6),
                        style: StrokeStyle(lineWidth: edgeWidth * 0.45, dash: [1.5, edgeWidth * 0.55]))
                .padding(edgeWidth / 2)
                .rotationEffect(.degrees(spinning ? 360 : 0))
        }
        .frame(width: diameter, height: diameter)
        .animation(shouldAnimate ? .easeInOut(duration: 0.6) : nil, value: context)
        .onAppear { isVisible = true }
        .onScrollVisibilityChange(threshold: 0.1) { isVisible = $0 }
        .onChange(of: shouldAnimate) { _, animate in
            if animate { startAnimations() } else { stopAnimations() }
        }
        .onDisappear {
            isVisible = false
            stopAnimations()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func startAnimations() {
        withAnimation(.linear(duration: 8).repeatForever(autoreverses: false)) {
            spinning = true
        }
    }

    private func stopAnimations() {
        withAnimation(nil) {
            spinning = false
        }
    }
}
