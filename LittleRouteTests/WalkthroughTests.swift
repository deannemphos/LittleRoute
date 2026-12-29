import Testing
@testable import LittleRoute

struct WalkthroughTests {
    @Test func tipsStayOffInTestsUnlessAskedFor() {
        #expect(!Walkthrough.isEnabled)
        #expect(!Walkthrough.runs(testing: true, arguments: ["--ui-testing"]))
        #expect(Walkthrough.runs(testing: true, arguments: ["--ui-testing", "--tips"]))
        #expect(Walkthrough.runs(testing: false, arguments: []))
    }

    @Test func thePinComesFirstAndOnlyWhileItCanAsk() {
        #expect(Walkthrough.playerTip(located: false, canLocate: true, locked: false) == .locate)
        #expect(Walkthrough.playerTip(located: false, canLocate: true, locked: true) == .locate)
        #expect(Walkthrough.playerTip(located: false, canLocate: false, locked: false) == nil)
    }

    @Test func aHeldPlaceMattersMoreThanTheMap() {
        #expect(Walkthrough.playerTip(located: true, canLocate: true, locked: false) == .map)
        #expect(Walkthrough.playerTip(located: true, canLocate: true, locked: true) == .hold)
    }
}
