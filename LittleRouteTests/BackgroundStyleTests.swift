import Testing
import UIKit
@testable import LittleRoute

struct BackgroundStyleTests {
    @Test func everyStyleHasArtForEveryContext() {
        for style in BackgroundStyle.allCases {
            for context in MusicContext.allCases {
                #expect(UIImage(named: style.asset(for: context)) != nil, "\(style.asset(for: context)) is missing")
            }
        }
    }

    @Test func everyBackgroundHasAGlowInsideIt() {
        for style in BackgroundStyle.allCases {
            for context in MusicContext.allCases {
                let background = style.asset(for: context)
                for part in Glow.Part.allCases where part == .glow || context == .all {
                    let asset = part.asset(for: background)
                    #expect(UIImage(named: asset) != nil, "\(asset) is missing")
                    let frame = GlowFrames.all[asset]
                    #expect(frame.map { CGRect(x: 0, y: 0, width: 1.001, height: 1.001).contains($0) } == true, "\(asset) has no place")
                }
            }
        }
    }
}
