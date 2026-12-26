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
    }
}
