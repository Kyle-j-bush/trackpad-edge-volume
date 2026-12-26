enum Edge: String { case left, right }

enum EdgeGestureUpdate: Equatable {
    case idle, began, moved(deltaY: Double), ended, cancelled
}

struct EdgeGesture {
    private enum State {
        case ready, blocked
        case pending(Int32, Double, Double)
        case sliding(Int32, Double)
    }

    private let edge: Edge
    private var state = State.ready

    init(edge: Edge) {
        self.edge = edge
    }

    // Require a confirmed lift after an external interruption.
    mutating func reset() {
        state = .blocked
    }

    mutating func update(activeCount: Int, id: Int32, x: Double, y: Double) -> EdgeGestureUpdate {
        if activeCount == 0 {
            defer { state = .ready }
            if case .sliding = state { return .ended }
            return .idle
        }
        if case .blocked = state { return .idle }
        guard activeCount == 1, (0...1).contains(x), (0...1).contains(y) else {
            reset()
            return .cancelled
        }

        switch state {
        case .ready:
            let onEdge = edge == .left ? x <= 0.1 : x >= 0.9
            state = onEdge ? .pending(id, x, y) : .blocked
            return .idle
        case let .pending(finger, startX, startY) where finger == id:
            let dx = abs(x - startX), dy = abs(y - startY)
            guard max(dx, dy) >= 0.02 else { return .idle }
            guard dy >= 2 * dx else {
                reset()
                return .idle
            }
            state = .sliding(id, y)
            return .began
        case let .sliding(finger, previousY) where finger == id:
            guard y != previousY else { return .idle }
            state = .sliding(id, y)
            return .moved(deltaY: y - previousY)
        default:
            reset()
            return .cancelled
        }
    }
}
