import Testing
@testable import LittleRoute

struct ScrubTests {
    @Test func progressStaysWithinTheSong() {
        #expect(Scrub.progress(50, of: 200) == 0.25)
        #expect(Scrub.progress(300, of: 200) == 1)
        #expect(Scrub.progress(3, of: 0) == 0)
    }
}
