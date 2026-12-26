import Foundation

@main
struct ControlPadCheck {
    static func main() {
        assert(PadPreset.active(for: nil) == .standard)
        assert(PadPreset.active(for: "com.apple.Notes") == .standard)
        assert(PadPreset.active(for: "com.apple.finder") == .finder)
        assert(PadPreset.active(for: "com.spotify.client") == .spotify)
        assert(PadPreset.active(for: "com.apple.QuickTimePlayerX") == .quickTime)
        assert(PadPreset.standard.defaultButtons == PadAction.defaults)
        assert(PadPreset.allCases.allSatisfy { $0.defaultButtons.count == 5 })
        assert(PadPreset.finder.defaultButtons == [.homeFolder, .downloadsFolder, .applicationsFolder, .desktop, .screenshot])
        assert(PadPreset.spotify.defaultButtons == [.previousTrack, .seekBack, .playback, .seekForward, .nextTrack])
        assert(PadPreset.quickTime.defaultButtons == [.seekBack, .playback, .seekForward, .mute, .desktop])

        var pad = ControlPadGesture()
        var now = 0.0
        @discardableResult
        func touch(_ x: Double, _ y: Double, held: Bool = true, count: Int = 1, id: Int32 = 1) -> PadEvent {
            now += 0.01
            return pad.update(count: count, id: id, x: x, y: y, held: held, now: now)
        }
        func lift(_ held: Bool = true) -> PadEvent { touch(0, 0, held: held, count: 0) }

        assert(touch(0.1, 0.95, held: false) == .cancelled)
        touch(0.1, 0.95)
        assert(lift() == .cancelled)
        assert(lift() == .idle)

        for index in 0..<5 {
            assert(touch(Double(index) * 0.2 + 0.1, 0.95) == .buttonPreview(index))
            assert(lift() == .button(index))
        }
        touch(1, 0.95)
        assert(lift() == .button(4))
        touch(0.5, 0.95)
        assert(touch(0.605, 0.95) == .idle)
        assert(touch(0.62, 0.95) == .buttonPreview(3))
        assert(touch(0.595, 0.95) == .idle)
        assert(touch(0.95, 0.80) == .buttonPreview(4))
        assert(touch(0.05, 0.95) == .buttonPreview(0))
        assert(lift() == .button(0))
        touch(0.5, 0.95)
        assert(touch(0.5, 0.70) == .cancelled)
        assert(lift() == .cancelled)
        touch(0.5, 0.95)
        assert(lift(false) == .cancelled)
        touch(0.5, 0.95)
        now += 0.6
        assert(lift() == .button(2))

        for (x, rail) in [(0.03, PadRail.brightness), (0.97, .volume)] {
            assert(touch(x, 0.5) == .rail(rail, .idle))
            assert(touch(x, 0.625) == .rail(rail, .began))
            assert(touch(x, 0.75) == .rail(rail, .moved(deltaY: 0.125)))
            assert(lift() == .rail(rail, .ended))
        }
        touch(0.97, 0.5)
        touch(0.97, 0.6)
        assert(touch(0.97, 0.7, held: false) == .cancelled)
        assert(touch(0.97, 0.8) == .idle)
        assert(lift() == .cancelled)
        touch(0.97, 0.5)
        assert(touch(0.97, 0.55, count: 2) == .cancelled)
        assert(lift() == .cancelled)

        touch(0.25, 0.05)
        touch(0.52, 0.06)
        touch(0.75, 0.07)
        assert(lift() == .seek(0.5))
        touch(0.75, 0.05)
        touch(0.25, 0.05)
        assert(lift() == .seek(-0.5))
        touch(0.25, 0.05)
        touch(0.26, 0.13)
        assert(lift() == .cancelled)

        func draw(steps: Int, reverse: Bool = false) {
            for index in 0...steps {
                let angle = Double(index) * .pi / 24 * (reverse ? -1 : 1)
                touch(0.5 + 0.12 * cos(angle), 0.5 + 0.2 * sin(angle))
            }
        }
        draw(steps: 48)
        assert(lift() == .missionControl)
        draw(steps: 48, reverse: true)
        assert(lift() == .missionControl)
        // Hand-drawn circles stop early or run over.
        for steps in [42, 56, 62] {
            draw(steps: steps)
            assert(lift() == .missionControl)
        }
        draw(steps: 34)
        assert(lift() == .idle)
        for index in 0...30 { touch(0.2 + Double(index) * 0.02, 0.5) }
        assert(lift() == .idle)
        for index in 0...60 { touch(0.3 + 0.1 * abs(sin(Double(index) * 0.2)), 0.3 + Double(index) * 0.005) }
        assert(lift() == .idle)
        for index in 0...48 {
            let angle = Double(index) * .pi / 24
            touch(0.5 + 0.12 * sin(angle), 0.5 + 0.2 * sin(2 * angle))
        }
        assert(lift() == .idle)
        draw(steps: 48)
        assert(lift(false) == .cancelled)
    }
}
