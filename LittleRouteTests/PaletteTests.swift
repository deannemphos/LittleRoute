import SwiftUI
import Testing
@testable import LittleRoute

struct PaletteTests {
    private func luminance(_ color: Color) -> Double {
        let linear = color.resolve(in: EnvironmentValues())
        return 0.2126 * Double(linear.linearRed) + 0.7152 * Double(linear.linearGreen) + 0.0722 * Double(linear.linearBlue)
    }

    private func contrast(_ first: Color, _ second: Color) -> Double {
        let levels = [luminance(first), luminance(second)].sorted()
        return (levels[1] + 0.05) / (levels[0] + 0.05)
    }

    @Test(arguments: [Palette.paperDay, .paperNight])
    func textIsReadableOnPaper(paper: Palette) {
        for surface in [paper.ground, paper.tone, paper.art] {
            #expect(contrast(paper.ink, surface) >= 4.5)
            #expect(contrast(paper.sub, surface) >= 4.5)
        }
    }

    @Test(arguments: [Palette.paperDay, .paperNight])
    func anEmptyTickShowsWithoutAnOutline(paper: Palette) {
        #expect(contrast(paper.shade, paper.ground) >= 1.5)
        #expect(contrast(paper.ink, paper.shade) >= 4.5)
    }

    @Test(arguments: MusicContext.allCases)
    func everyBubbleStandsOutOnNightPaper(context: MusicContext) {
        let palette = context.palette
        let fill = palette[keyPath: palette.fill(on: .paperNight)]
        #expect(contrast(fill, Palette.paperNight.ground) >= 2.8)
        #expect(contrast(palette.ink, fill) >= 4.5)
    }

    @Test(arguments: MusicContext.allCases)
    func bubblesKeepTheirGroundElsewhere(context: MusicContext) {
        #expect(context.palette.fill(on: .paperDay) == \Palette.ground)
        #expect(context.palette.fill(on: context.palette) == \Palette.ground)
    }
}
