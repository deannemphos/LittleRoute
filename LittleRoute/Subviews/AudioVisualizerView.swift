import SwiftUI

/// Spectrum bars for the main view. Decorative: hidden from VoiceOver, and the
/// audio tap only runs while the bars are visible, moving and audible.
struct AudioVisualizerView: View {
    let isPlaying: Bool
    var tint: Color
    var height: CGFloat = 36
    var theme: AppTheme = .defaultTheme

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
            if theme == .rally {
                drawBlocks(levels, in: &context, size: size)
            } else {
                drawBars(levels, in: &context, size: size)
            }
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

    private func drawBlocks(_ levels: [Float], in context: inout GraphicsContext, size: CGSize) {
        let spacing: CGFloat = 4
        let stride = (size.width + spacing) / CGFloat(levels.count)
        let width = max(0, stride - spacing)
        var warm = Path()
        var hot = Path()
        for (index, level) in levels.enumerated() {
            let height = 5 + (size.height - 6) * CGFloat(level)
            let rect = CGRect(x: CGFloat(index) * stride, y: size.height - height - 1, width: width, height: height)
            let block = Path(roundedRect: rect, cornerRadius: 2)
            if index.isMultiple(of: 2) { warm.addPath(block) } else { hot.addPath(block) }
        }
        context.fill(warm, with: .color(Rally.marigold))
        context.fill(hot, with: .color(Rally.rosso))
        var outlines = warm
        outlines.addPath(hot)
        context.stroke(outlines, with: .color(Rally.ink), lineWidth: 1.5)
    }
}
