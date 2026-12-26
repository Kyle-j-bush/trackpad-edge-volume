import AppKit

private struct EdgeCheck: Equatable {
    var up = false
    var down = false
    var lift = false

    mutating func observe(_ update: EdgeGestureUpdate) {
        switch update {
        case .moved(let deltaY):
            if deltaY > 0 { up = true }
            if deltaY < 0 { down = true }
        case .ended:
            lift = true
        default:
            break
        }
    }

    var summary: String {
        "Up: \(up ? "seen" : "—")    Down: \(down ? "seen" : "—")    Lift: \(lift ? "seen" : "—")"
    }
}

@MainActor
private final class TrackpadProbe: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private let status = NSTextField(wrappingLabelWithString: "")
    private let results = NSTextField(labelWithString: "")
    private var left = EdgeGesture(edge: .left)
    private var right = EdgeGesture(edge: .right)
    private var leftCheck = EdgeCheck()
    private var rightCheck = EdgeCheck()
    private var secondFingerCancelled = false
    private var sawTouch = false
    private var isListening = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let instructions = NSTextField(wrappingLabelWithString:
            "Focus another app while leaving this window visible. Slide one finger up and down along each physical edge, then lift. During one slide, place a second finger on the pad.")
        let privacy = NSTextField(labelWithString: "This diagnostic does not control volume or save touch data.")
        privacy.textColor = .secondaryLabelColor
        status.lineBreakMode = .byWordWrapping
        results.maximumNumberOfLines = 0

        let panel = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 510, height: 235),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        panel.title = "Trackpad Edge Check"
        panel.isReleasedWhenClosed = false
        let stack = NSStackView(views: [instructions, status, results, privacy])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        if let content = panel.contentView {
            content.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
                stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
                stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
                stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -16),
                instructions.widthAnchor.constraint(equalTo: stack.widthAnchor),
                status.widthAnchor.constraint(equalTo: stack.widthAnchor),
            ])
        }
        window = panel
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate()

        let notifications = NSWorkspace.shared.notificationCenter
        notifications.addObserver(self, selector: #selector(willSleep(_:)),
                                  name: NSWorkspace.willSleepNotification, object: nil)
        notifications.addObserver(self, selector: #selector(didWake(_:)),
                                  name: NSWorkspace.didWakeNotification, object: nil)
        renderResults()
        start()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        stop()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc private func willSleep(_ notification: Notification) {
        stop()
    }

    @objc private func didWake(_ notification: Notification) {
        start()
    }

    private func start() {
        left = EdgeGesture(edge: .left)
        right = EdgeGesture(edge: .right)
        sawTouch = false
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let error = TEVStart(trackpadFrame, context) {
            status.stringValue = "Input unavailable: \(String(cString: error))"
        } else {
            isListening = true
            status.stringValue = "Listening for touches. No data received yet."
        }
    }

    private func stop() {
        isListening = false
        TEVStop()
    }

    fileprivate func receive(count: Int, id: Int32, x: Double, y: Double) {
        guard isListening else { return }
        if count > 0 && !sawTouch {
            status.stringValue = "Receiving touch data."
            sawTouch = true
        } else if count < 0 && !sawTouch {
            status.stringValue = "Trackpad sent data that did not match the expected format."
        }

        let leftUpdate = left.update(activeCount: count, id: id, x: x, y: y)
        let rightUpdate = right.update(activeCount: count, id: id, x: x, y: y)
        let previous = (leftCheck, rightCheck, secondFingerCancelled)
        leftCheck.observe(leftUpdate)
        rightCheck.observe(rightUpdate)
        if count > 1 && (leftUpdate == .cancelled || rightUpdate == .cancelled) {
            secondFingerCancelled = true
        }
        if previous != (leftCheck, rightCheck, secondFingerCancelled) {
            renderResults()
        }
    }

    private func renderResults() {
        results.stringValue = """
            Left edge: \(leftCheck.summary)
            Right edge: \(rightCheck.summary)
            Two-finger cancellation: \(secondFingerCancelled ? "seen" : "—")
            """
    }
}

private let trackpadFrame: TEVFrameCallback = { count, id, x, y, context in
    guard let context else { return }
    let probe = Unmanaged<TrackpadProbe>.fromOpaque(context).takeUnretainedValue()
    DispatchQueue.main.async {
        probe.receive(count: Int(count), id: id, x: Double(x), y: Double(y))
    }
}

@main
private struct ProbeMain {
    @MainActor static func main() {
        let app = NSApplication.shared
        let probe = TrackpadProbe()
        app.delegate = probe
        withExtendedLifetime(probe) { app.run() }
    }
}
