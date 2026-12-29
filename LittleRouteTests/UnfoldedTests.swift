import CoreGraphics
import Testing
@testable import LittleRoute

struct UnfoldedTests {
    @Test func queueTakesAThirdOfAnOpenDuo() {
        #expect(Unfolded.queueWidth(in: CGSize(width: 951, height: 669), isPhone: true) == 317)
        #expect(Unfolded.queueWidth(in: CGSize(width: 669, height: 951), isPhone: true) == 223)
    }

    @Test func duoIsKnownOpenOrClosed() {
        #expect(Unfolded.isDuo(CGSize(width: 951, height: 669), isPhone: true))
        #expect(Unfolded.isDuo(CGSize(width: 466, height: 678), isPhone: true))
        #expect(!Unfolded.isDuo(CGSize(width: 440, height: 956), isPhone: true))
        #expect(!Unfolded.isDuo(CGSize(width: 820, height: 1180), isPhone: false))
    }

    @Test func otherScreensKeepTheQueueButton() {
        #expect(Unfolded.queueWidth(in: CGSize(width: 466, height: 678), isPhone: true) == nil)
        #expect(Unfolded.queueWidth(in: CGSize(width: 956, height: 440), isPhone: true) == nil)
        #expect(Unfolded.queueWidth(in: CGSize(width: 1180, height: 820), isPhone: false) == nil)
    }
}
