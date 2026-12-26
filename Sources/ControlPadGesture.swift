import Foundation

enum PadMode: String, CaseIterable { case volumeOnly, controlPad }
enum PadRail: Equatable { case volume, brightness }

enum PadAction: String, CaseIterable, Identifiable {
    case notes, screenshot, desktop, homeFolder, downloadsFolder, applicationsFolder
    case playback, previousTrack, nextTrack, seekBack, seekForward, mute, missionControl, off

    static let defaults: [Self] = [.notes, .screenshot, .desktop, .playback, .mute]
    var id: Self { self }
    var title: String {
        switch self {
        case .notes: "Notes"
        case .screenshot: "Screenshot"
        case .desktop: "Show Desktop"
        case .homeFolder: "Home"
        case .downloadsFolder: "Downloads"
        case .applicationsFolder: "Applications"
        case .seekBack: "Back 15s"
        case .seekForward: "Forward 15s"
        case .playback: "Play / Pause"
        case .previousTrack: "Previous Track"
        case .nextTrack: "Next Track"
        case .mute: "Mute"
        case .missionControl: "Mission Control"
        case .off: "Off"
        }
    }
    var symbol: String {
        switch self {
        case .notes: "note.text"
        case .screenshot: "viewfinder"
        case .desktop: "desktopcomputer"
        case .homeFolder: "house"
        case .downloadsFolder: "arrow.down.circle"
        case .applicationsFolder: "square.grid.2x2"
        case .seekBack: "gobackward.15"
        case .seekForward: "goforward.15"
        case .playback: "playpause"
        case .previousTrack: "backward.end"
        case .nextTrack: "forward.end"
        case .mute: "speaker.slash"
        case .missionControl: "rectangle.3.group"
        case .off: "minus"
        }
    }
}

enum PadPreset: String, CaseIterable, Identifiable {
    case standard, finder, spotify, quickTime

    var id: Self { self }
    var title: String {
        switch self {
        case .standard: "Default"
        case .finder: "Finder"
        case .spotify: "Spotify"
        case .quickTime: "QuickTime"
        }
    }

    var defaultButtons: [PadAction] {
        switch self {
        case .standard: PadAction.defaults
        case .finder: [.homeFolder, .downloadsFolder, .applicationsFolder, .desktop, .screenshot]
        case .spotify: [.previousTrack, .seekBack, .playback, .seekForward, .nextTrack]
        case .quickTime: [.seekBack, .playback, .seekForward, .mute, .desktop]
        }
    }

    static func active(for bundleIdentifier: String?) -> Self {
        switch bundleIdentifier {
        case "com.apple.finder": .finder
        case "com.spotify.client": .spotify
        case "com.apple.QuickTimePlayerX": .quickTime
        default: .standard
        }
    }
}

enum PadEvent: Equatable {
    case idle, cancelled, rail(PadRail, EdgeGestureUpdate), buttonPreview(Int), button(Int), missionControl, seek(Double)
}

struct ControlPadGesture {
    private struct Point {
        let x: Double
        let y: Double

        func distance(to other: Point) -> Double { hypot(x - other.x, y - other.y) }
    }

    private enum Zone {
        case button(Int), rail(PadRail), center, media
    }

    private var blocked = false
    private var finger: Int32?
    private var zone: Zone?
    private var start = Point(x: 0, y: 0)
    private var last = Point(x: 0, y: 0)
    private var startedAt = 0.0
    private var railGesture = EdgeGesture(edge: .right)
    private var path: [Point] = []
    private var seekTravel = 0.0

    mutating func reset(waitForLift: Bool = false) {
        self = ControlPadGesture()
        blocked = waitForLift
    }

    mutating func update(count: Int, id: Int32, x: Double, y: Double,
                         held: Bool, now: Double) -> PadEvent {
        if count == 0 {
            guard finger != nil || blocked else { return .idle }
            defer { reset() }
            guard held, !blocked, let zone else { return .cancelled }
            switch zone {
            case .button(let index):
                return .button(index)
            case .rail(let rail):
                let event = railGesture.update(activeCount: 0, id: id, x: x, y: y)
                return .rail(rail, event)
            case .media:
                return seekTravel == 0 ? .idle : .seek(seekTravel)
            case .center:
                return isCircle ? .missionControl : .idle
            }
        }

        guard !blocked else { return .idle }
        guard held, count == 1, (0...1).contains(x), (0...1).contains(y),
              finger == nil || finger == id else {
            reset(waitForLift: true)
            return .cancelled
        }

        let point = Point(x: x, y: y)
        if finger == nil {
            finger = id
            start = point
            last = point
            startedAt = now
            if y >= 0.85 {
                let index = min(4, Int(x * 5))
                zone = .button(index)
                return .buttonPreview(index)
            } else if y <= 0.13 {
                zone = .media
            } else if x <= 0.1 {
                zone = .rail(.brightness)
                railGesture = EdgeGesture(edge: .left)
            } else if x >= 0.9 {
                zone = .rail(.volume)
            } else {
                zone = .center
                path = [point]
            }
        }
        defer { if !blocked { last = point } }
        switch zone {
        case .rail(let rail):
            return .rail(rail, railGesture.update(activeCount: 1, id: id, x: x, y: y))
        case .button(let index):
            // Drag down out of the strip to cancel.
            guard y >= 0.72 else {
                reset(waitForLift: true)
                return .cancelled
            }
            // Go a little past an edge before switching, so the highlight doesn't flicker.
            let low = Double(index) * 0.2 - 0.015, high = Double(index + 1) * 0.2 + 0.015
            if !(low...high).contains(x) {
                let next = min(4, Int(x * 5))
                zone = .button(next)
                return .buttonPreview(next)
            }
        case .media:
            let dx = x - start.x
            let dy = abs(y - start.y)
            if seekTravel == 0 && dy > 0.03 && dy * 2 > abs(dx) {
                reset(waitForLift: true)
            } else if abs(dx) > 0.025 || seekTravel != 0 {
                seekTravel = dx
            }
        case .center:
            guard path.count < 400, now - startedAt < 5 else {
                reset(waitForLift: true)
                return .cancelled
            }
            if let previous = path.last, point.distance(to: previous) > 0.009 { path.append(point) }
        case nil:
            break
        }
        return .idle
    }

    // Loose on purpose: only circles use the center, so this just rules out swipes and scribbles.
    private var isCircle: Bool {
        guard path.count >= 12 else { return false }
        let xs = path.map(\.x), ys = path.map(\.y)
        let left = xs.min()!, right = xs.max()!, bottom = ys.min()!, top = ys.max()!
        let width = right - left, height = top - bottom
        guard width >= 0.07, height >= 0.10, (0.3...1.3).contains(width / height) else { return false }
        func scaled(_ point: Point) -> Point {
            Point(x: (point.x - left) / width - 0.5, y: (point.y - bottom) / height - 0.5)
        }
        let unit = path.map(scaled)
        guard unit.allSatisfy({ (0.25...0.72).contains(hypot($0.x, $0.y)) }) else { return false }
        var turn = 0.0
        var travel = 0.0
        for (a, b) in zip(unit, unit.dropFirst()) {
            let angle = atan2(a.x * b.y - a.y * b.x, a.x * b.x + a.y * b.y)
            turn += angle
            travel += abs(angle)
        }
        // Allow stopping a little early or running past the start.
        return (1.6 * .pi...2.8 * .pi).contains(abs(turn)) && abs(turn) >= 0.85 * travel
    }
}
