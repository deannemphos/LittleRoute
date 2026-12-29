import Testing
@testable import LittleRoute

struct DebugModeTests {
    @Test func contextIsForcedOnlyWhenEnabledWithAKnownKey() {
        #expect(DebugMode.forcedContext(enabled: true, key: MusicContext.beach.storageKey) == .beach)
        #expect(DebugMode.forcedContext(enabled: false, key: MusicContext.beach.storageKey) == nil)
        #expect(DebugMode.forcedContext(enabled: true, key: "") == nil)
    }
}
