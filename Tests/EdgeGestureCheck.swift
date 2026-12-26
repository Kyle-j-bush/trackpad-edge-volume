@main
struct EdgeGestureCheck {
    static func main() {
        for edge in [Edge.left, .right] {
            var gesture = EdgeGesture(edge: edge)
            let x = edge == .left ? 0.1 : 0.9
            func frame(_ y: Double, at position: Double? = nil, count: Int = 1,
                       id: Int32 = 1, expect: EdgeGestureUpdate = .idle, line: UInt = #line) {
                let result = gesture.update(activeCount: count, id: id, x: position ?? x, y: y)
                assert(result == expect, "\(edge): got \(result), expected \(expect)", line: line)
            }

            frame(0.5)
            frame(0.51)
            frame(0, count: 0)

            for start in [0.5, 1 - x] {
                frame(0.5, at: start)
                frame(0.5)
                frame(0.75)
                frame(0, count: 0)
            }

            frame(0.5)
            frame(0.51, at: 0.5)
            frame(0.75)
            frame(0, count: 0)

            frame(0.5)
            frame(0.53, at: x + 0.01, expect: .began)
            frame(0.53)
            frame(1, at: 0.5, expect: .moved(deltaY: 1 - 0.53))
            frame(0.875, at: 0.5, expect: .moved(deltaY: -0.125))
            frame(0, expect: .moved(deltaY: -0.875))
            frame(0.125, expect: .moved(deltaY: 0.125))
            frame(.nan, count: 0, expect: .ended)
            frame(0, count: 0)

            for (count, id, position, y) in [(2, Int32(1), x, 0.5), (1, 2, x, 0.5),
                                              (1, 1, .nan, 0.5), (1, 1, x, .infinity),
                                              (1, 1, -0.01, 0.5), (1, 1, x, 1.01)] {
                frame(0.5)
                frame(0.45, expect: .began)
                frame(y, at: position, count: count, id: id, expect: .cancelled)
                frame(0.5)
                frame(0.75)
                frame(0, count: 0)
            }

            frame(0.5, count: 2, expect: .cancelled)
            frame(0.5)
            frame(0.75)
            frame(0, count: 0)

            frame(0.5)
            gesture.reset()
            frame(0.75)
            frame(0.25)
            frame(0, count: 0)
            frame(0.5)
            frame(0.45, expect: .began)
            frame(0, count: 0, expect: .ended)
        }

        checkFineControl()
    }

    private static func checkFineControl() {
        /// The overall gain of a steady stroke at `speed` pad heights per second.
        func gain(speed: Double, distance: Double = 0.5, rate: Double = 120, up: Bool = true) -> Double {
            var control = RailFineControl()
            control.reset(now: 100)
            let frames = Int((distance / speed * rate).rounded())
            let step = (up ? distance : -distance) / Double(frames)
            var total = 0.0
            for frame in 1...frames {
                total += control.adjustedDelta(step, now: 100 + Double(frame) / rate)
            }
            return total / distance
        }

        // Slow is finer, fast is about the original gain or a little more, and it rises between.
        let gains = [0.05, 0.25, 0.5, 0.8, 1.2, 2].map { gain(speed: $0) }
        assert(gains[0] < 0.45, "\(gains)")
        assert(zip(gains, gains.dropFirst()).allSatisfy { $0 < $1 }, "\(gains)")
        assert((0.95...1.2).contains(gains[5]), "\(gains)")

        // Up and down match, and the frame rate barely matters.
        for speed in [0.05, 0.5, 2] {
            assert(abs(gain(speed: speed) + gain(speed: speed, up: false)) < 1e-9)
            assert(abs(gain(speed: speed) - gain(speed: speed, rate: 60)) < 0.08)
        }

        // Speeding up suddenly changes the gain gradually, always staying in range.
        var control = RailFineControl()
        control.reset(now: 0)
        var now = 0.0, previous = 0.4
        for frame in 0..<120 {
            now += 1.0 / 120
            let delta = (frame < 60 ? 0.05 : 1.5) / 120
            let ratio = control.adjustedDelta(delta, now: now) / delta
            assert((0.4 - 1e-9...1.2 + 1e-9).contains(ratio))
            assert(ratio >= previous - 1e-9 && ratio - previous < 0.25, "\(previous) to \(ratio)")
            previous = ratio
        }
        assert(previous > 1.15)

        // After a pause the old speed is forgotten.
        assert(abs(control.adjustedDelta(0.005, now: now + 1) / 0.005 - 0.4) < 0.01)

        // So is the last slide's speed after a reset.
        for frame in 1...30 { _ = control.adjustedDelta(0.02, now: now + 1 + Double(frame) / 120) }
        control.reset(now: 10)
        assert(control.adjustedDelta(0.0004, now: 10 + 1.0 / 120) / 0.0004 < 0.45)

        // Repeated, tiny and backward timestamps keep the direction and stay bounded.
        for time in [10.0, 10, 10 + 1e-12, 9, 9, 10] {
            for delta in [0.01, -0.01] {
                let result = control.adjustedDelta(delta, now: time)
                assert(result * delta > 0 && abs(result) <= abs(delta) * 1.2 + 1e-12)
            }
        }

        // Unreadable samples do nothing and don't spoil the next one.
        control.reset(now: 20)
        assert(control.adjustedDelta(.nan, now: 20.01) == 0)
        assert(control.adjustedDelta(0.01, now: .infinity) == 0)
        assert(control.adjustedDelta(0, now: 20.01) == 0)
        assert(control.adjustedDelta(0.0004, now: 20.02) > 0)

        // A finger trembling in place doesn't drift.
        control.reset(now: 30)
        var drift = 0.0
        for frame in 1...1200 {
            drift += control.adjustedDelta(frame.isMultiple(of: 2) ? 0.001 : -0.001,
                                           now: 30 + Double(frame) / 120)
        }
        assert(abs(drift) < 0.001, "\(drift)")
    }
}
