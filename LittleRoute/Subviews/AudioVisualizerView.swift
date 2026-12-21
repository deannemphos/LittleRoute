import SwiftUI

/// Spectrum bars for the main view. Decorative: hidden from VoiceOver, and the
/// audio tap only runs while the bars are visible, moving and audible.
struct AudioVisualizerView: View {
    let isPlaying: Bool
    var tint: Color
    var height: CGFloat = 36

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isVisible = false
    private let graph = AudioGraph.shared

    private var isActive: Bool {
        isVisible && scenePhase == .active && !reduceMotion && isPlaying
    }

    var body: some View {
        let levels = isActive ? graph.levels : Spectrum.silence
        Canvas { context, size in
            drawBars(levels, in: &context, size: size)
        }
        .frame(height: height)
        .accessibilityHidden(true)
        .onAppear { isVisible = true }
        .onScrollVisibilityChange(threshold: 0.1) { isVisible = $0 }
        .onDisappear {
            isVisible = false
            graph.setVisualizing(false)
        }
        .onChange(of: isActive, initial: true) { _, active in graph.setVisualizing(active) }
    }

    private func drawBars(_ levels: [Float], in context: inout GraphicsContext, size: CGSize) {
        let spacing: CGFloat = 3
        let stride = (size.width + spacing) / CGFloat(levels.count)
        let width = max(0, stride - spacing)
        var bars = Path()
        for (index, level) in levels.enumerated() {
            let height = 3 + (size.height - 3) * CGFloat(level)
            let rect = CGRect(x: CGFloat(index) * stride, y: size.height - height, width: width, height: height)
            let radius = min(width, height) / 2
            bars.addRoundedRect(in: rect, cornerSize: CGSize(width: radius, height: radius))
        }
        context.fill(bars, with: .color(tint))
    }

}
