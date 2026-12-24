import CoreGraphics

/// One row carried through a list. The order changes as it passes the middle of each neighbour.
struct RowDrag: Equatable {
    let id: String
    private(set) var order: [String]
    /// How far the row is drawn from its place in `order`.
    private(set) var offset: CGFloat = 0
    private var grabbedAt: CGFloat

    init(id: String, order: [String], at y: CGFloat) {
        self.id = id
        self.order = order
        grabbedAt = y
    }

    mutating func follow(_ y: CGFloat, height: (String) -> CGFloat) {
        guard var index = order.firstIndex(of: id) else { return }
        offset = y - grabbedAt
        while index + 1 < order.count {
            let step = height(order[index + 1])
            guard offset > step / 2 else { break }
            order.swapAt(index, index + 1)
            index += 1
            grabbedAt += step
            offset -= step
        }
        while index > 0 {
            let step = height(order[index - 1])
            guard offset < -step / 2 else { break }
            order.swapAt(index, index - 1)
            index -= 1
            grabbedAt -= step
            offset += step
        }
    }

    /// `songs` in this order. Ones that arrived since the drag began come last.
    func arrange(_ songs: [Song]) -> [Song] {
        var waiting = Dictionary(songs.map { ($0.listeningID, $0) }, uniquingKeysWith: { first, _ in first })
        let placed = order.compactMap { waiting.removeValue(forKey: $0) }
        return placed + songs.filter { waiting[$0.listeningID] != nil }
    }
}
