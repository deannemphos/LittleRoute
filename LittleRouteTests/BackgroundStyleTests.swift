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
}
