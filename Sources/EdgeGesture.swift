enum Edge: String { case left, right }

enum EdgeGestureUpdate: Equatable {
    case idle, began, moved(deltaY: Double), ended, cancelled
}

/// Scales rail movement by finger speed: slow strokes are finer, fast ones slightly coarser.
/// Distances are fractions of the trackpad's height; times are in seconds.
struct RailFineControl {
    private static let slowGain = 0.4, fastGain = 1.2
    private static let slowSpeed = 0.1, fastSpeed = 1.2
    private static let smoothing = 0.04

    private var speed = 0.0
    private var lastTime = 0.0

    /// Call when a slide begins, so it starts fine and never inherits the last slide's speed.
    mutating func reset(now: Double) {
        speed = 0
        lastTime = now
    }

    mutating func adjustedDelta(_ delta: Double, now: Double) -> Double {
        guard delta.isFinite, now.isFinite else { return 0 }
        let elapsed = max(0, now - lastTime)
        lastTime = now
        // A low-pass filter of abs(delta) / elapsed, arranged so a tiny or zero interval can't
        // blow up. A long one forgets the old speed, so movement after a pause starts fine.
        speed = (speed * Self.smoothing + abs(delta)) / (Self.smoothing + elapsed)
        let t = min(1, max(0, (speed - Self.slowSpeed) / (Self.fastSpeed - Self.slowSpeed)))
        return delta * (Self.slowGain + (Self.fastGain - Self.slowGain) * t * t * (3 - 2 * t))
    }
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
