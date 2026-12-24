import CoreGraphics
import Testing
@testable import LittleRoute

struct RowDragTests {
    @Test func aRowPassesANeighbourAtItsMiddle() {
        var drag = RowDrag(id: "a", order: ["a", "b", "c"], at: 30)
        drag.follow(59) { _ in 60 }
        #expect(drag.order == ["a", "b", "c"])
        #expect(drag.offset == 29)
        drag.follow(61) { _ in 60 }
        #expect(drag.order == ["b", "a", "c"])
        #expect(drag.offset == -29)
        drag.follow(60.5) { _ in 60 }
        #expect(drag.order == ["b", "a", "c"])
        drag.follow(29) { _ in 60 }
        #expect(drag.order == ["a", "b", "c"])
        #expect(drag.offset == -1)
    }

    @Test func aFastDragPassesSeveralRowsOfDifferentHeights() {
        let heights: [String: CGFloat] = ["b": 60, "c": 100]
        var drag = RowDrag(id: "a", order: ["a", "b", "c"], at: 0)
        drag.follow(400) { heights[$0] ?? 60 }
        #expect(drag.order == ["b", "c", "a"])
        #expect(drag.offset == 240)
        drag.follow(-10) { heights[$0] ?? 60 }
        #expect(drag.order == ["a", "b", "c"])
        #expect(drag.offset == -10)
    }

    @Test @MainActor func songsThatArriveDuringADragComeLast() {
        let songs = ["a", "b", "c", "new"].map { Song(title: $0, songName: $0, artist: nil, locations: []) }
        let ids = songs.map(\.listeningID)
        var drag = RowDrag(id: ids[0], order: Array(ids.prefix(3)), at: 0)
        drag.follow(50) { _ in 60 }
        #expect(drag.arrange([songs[0], songs[2], songs[3]]).map(\.songName) == ["a", "c", "new"])
        #expect(drag.arrange(songs).map(\.songName) == ["b", "a", "c", "new"])
    }
}
