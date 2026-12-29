import Testing
@testable import LittleRoute

struct PulseLevelTests {
    @Test(arguments: [0.05, 1.0]) func quietAndLoudSongsBothUseTheWholeRange(volume: Double) {
        var pulse = PulseLevel()
        let levels = (0..<400).map { pulse.update($0.isMultiple(of: 4) ? 0.5 * volume : 0.2 * volume) }
        #expect(levels.allSatisfy { (0...1).contains($0) })
        #expect(levels.suffix(8).max()! > 0.9)
        #expect(levels.suffix(8).min()! < 0.1)
    }

    @Test func silenceDoesNotPulse() {
        var pulse = PulseLevel()
        #expect(pulse.update(0) == 0)
    }
}
