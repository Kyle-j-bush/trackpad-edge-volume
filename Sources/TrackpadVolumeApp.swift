import AppKit
import CoreAudio
import CoreGraphics
import SwiftUI

private final class Session: Sendable {
    let app: TrackpadVolumeApp
    init(_ app: TrackpadVolumeApp) { self.app = app }
}

func rightCommandIsDown() -> Bool {
    // kVK_RightCommand and NX_DEVICERCMDKEYMASK from the macOS SDK.
    CGEventSource.keyState(.combinedSessionState, key: 0x36)
        || CGEventSource.flagsState(.hidSystemState).rawValue & 0x10 != 0
}

private let trackpadFrame: TEVFrameCallback = { count, id, x, y, context in
    guard let context else { return }
    let session = Unmanaged<Session>.fromOpaque(context).takeUnretainedValue()
    let held = rightCommandIsDown()
    if held { session.app.pointerLock.pin() }
    let now = ProcessInfo.processInfo.systemUptime
    DispatchQueue.main.async {
        guard session.app.session === session else { return }
        session.app.receive(count: Int(count), id: id, x: Double(x), y: Double(y), held: held, now: now)
    }
}

// A click takes a few milliseconds, so play it away from the main thread.
private let tickQueue = DispatchQueue(label: "ticks", qos: .userInteractive)
private func playTick(_ click: Int32) { tickQueue.async { TEVTick(click) } }

@MainActor
private final class TrackpadVolumeApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private enum Output {
        case audio(SystemVolume.Output), display(ScreenBrightness.Display)
    }
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let status = NSMenuItem()
    private let right = NSMenuItem(title: "Right Edge", action: #selector(selectEdge(_:)), keyEquivalent: "")
    private let left = NSMenuItem(title: "Left Edge", action: #selector(selectEdge(_:)), keyEquivalent: "")
    private let pause = NSMenuItem(title: "Pause", action: #selector(togglePause), keyEquivalent: "")
    private let modeToggle = NSMenuItem(title: "", action: #selector(toggleMode), keyEquivalent: "")
    private let hapticToggle = NSMenuItem(title: "Haptic Ticks", action: #selector(toggleHaptics), keyEquivalent: "")
    private let markVolume = NSMenuItem(title: "Mark Current Volume", action: #selector(markCurrentVolume), keyEquivalent: "")
    private let clearVolume = NSMenuItem(title: "Clear Volume Mark", action: #selector(clearVolumeMark), keyEquivalent: "")
    private var edge = Edge(rawValue: UserDefaults.standard.string(forKey: "edge") ?? "") ?? .right
    private lazy var gesture = EdgeGesture(edge: edge)
    private var pad = ControlPadGesture()
    private var mode = PadMode(rawValue: UserDefaults.standard.string(forKey: "mode") ?? "") ?? .volumeOnly
    private var layouts: [PadPreset: [PadAction]] = {
        Dictionary(uniqueKeysWithValues: PadPreset.allCases.map { preset in
            let defaults = preset.defaultButtons
            let stored = UserDefaults.standard.stringArray(forKey: TrackpadVolumeApp.layoutKey(preset)) ?? []
            let actions = stored.compactMap(PadAction.init(rawValue:))
            return (preset, stored.count == defaults.count && actions.count == defaults.count ? actions : defaults)
        })
    }()
    private var automaticPresets = !UserDefaults.standard.bool(forKey: "automaticPresetsOff")
    private var presetAtTouch = PadPreset.standard
    private var settings: NSWindow?
    private var settingsModel: PadSettingsModel?
    fileprivate var session: Session?
    private var paused = false
    private var sleeping = false
    private var touching = false
    private var sawTouch = false
    private var slideFailure: String?
    private var activationTimer: Timer?
    private var padActive = false
    private lazy var overlay = PadOverlay()
    fileprivate let pointerLock = PointerLock()

    private let volume = SystemVolume()
    private var outputListener: AudioObjectPropertyListenerBlock?
    private var output: Output?
    private var playerAtTouch: MediaApp?
    private var fineControl = RailFineControl()
    private var target = 0.0
    private var floor = 0.0
    private var written = 0.0
    private var nextWrite = 0.0
    private var haptics = !UserDefaults.standard.bool(forKey: "hapticsOff")
    private var volumeMark: Double? = {
        let level = UserDefaults.standard.double(forKey: "volumeMark")
        return level > 0 && level < 1 ? level : nil
    }()
    private var volumeMarkArmed = true
    private var tickedAt = 0.0
    private var lastTick = 0.0

    func applicationDidFinishLaunching(_ notification: Notification) {
        let name = "Trackpad Edge Volume"
        item.button?.image = NSImage(systemSymbolName: "speaker.wave.2", accessibilityDescription: name)
        item.button?.setAccessibilityLabel(name)
        item.button?.toolTip = name
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(status)
        menu.addItem(.separator())
        for action in [right, left, modeToggle, hapticToggle, markVolume, clearVolume, pause] {
            action.target = self
            menu.addItem(action)
        }
        menu.addItem(.separator())
        let preferences = menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        preferences.target = self
        let quit = menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        item.menu = menu

        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(willSleep(_:)), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(didWake(_:)), name: NSWorkspace.didWakeNotification, object: nil)
        start()
        if !UserDefaults.standard.bool(forKey: "offeredSetup") {
            UserDefaults.standard.set(true, forKey: "offeredSetup")
            showPermissions()
        } else if CommandLine.arguments.contains("--settings") {
            showSettings()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    @objc private func showSettings() {
        if settings == nil {
            let model = PadSettingsModel(mode: mode, layouts: layouts, automaticPresets: automaticPresets)
            settingsModel = model
            let view = PadSettings(model: model, showSetup: { [weak self] in
                self?.showPermissions()
            }, modeChanged: { [weak self] in self?.setMode($0) },
               buttonsChanged: { [weak self] in self?.setButtons($0, $1) },
               automaticPresetsChanged: { [weak self] in self?.setAutomaticPresets($0) })
            let controller = NSHostingController(rootView: view)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 790, height: 417),
                                  styleMask: [.titled, .closable, .miniaturizable],
                                  backing: .buffered, defer: false)
            window.title = "Trackpad Edge Volume"
            window.appearance = NSAppearance(named: .aqua)
            window.isReleasedWhenClosed = false
            window.contentViewController = controller
            window.center()
            settings = window
        }
        NSApp.activate()
        settings?.makeKeyAndOrderFront(nil)
    }

    private func showPermissions() {
        showSettings()
        guard let settings, settings.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "Set up Control Pad"
        alert.informativeText = "Allow control of QuickTime Player and Spotify. macOS asks for each one separately."
        alert.addButton(withTitle: "Set Up")
        alert.addButton(withTitle: "Later")
        alert.beginSheetModal(for: settings) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            Task { @MainActor in await self?.requestPermissions() }
        }
    }

    private func requestPermissions() async {
        do {
            try await PadActions.openQuickTimeForSetup()
            await MediaApp.quickTime.requestAccess()
        } catch {
            overlay.flash(error.localizedDescription, symbol: "exclamationmark.circle")
        }
        // If Spotify is closed, macOS asks the first time it's used instead.
        if MediaApp.spotify.isRunning { await MediaApp.spotify.requestAccess() }
    }

    @objc private func toggleHaptics() {
        haptics.toggle()
        UserDefaults.standard.set(!haptics, forKey: "hapticsOff")
    }

    @objc private func markCurrentVolume() {
        do {
            let level = try volume.currentOutput().level
            let percent = Int((level * 100).rounded())
            guard (1...99).contains(percent) else {
                overlay.flash("Set a volume between 0% and 100%", symbol: "speaker.wave.2")
                return
            }
            volumeMark = level
            UserDefaults.standard.set(level, forKey: "volumeMark")
            overlay.flash("Volume marked at \(percent)%", symbol: "bookmark.fill")
        } catch {
            overlay.flash(error.localizedDescription, symbol: "exclamationmark.circle")
        }
    }

    @objc private func clearVolumeMark() {
        volumeMark = nil
        UserDefaults.standard.removeObject(forKey: "volumeMark")
    }

    @objc private func toggleMode() {
        setMode(mode == .controlPad ? .volumeOnly : .controlPad)
    }

    private func setMode(_ selected: PadMode) {
        guard mode != selected else { return }
        mode = selected
        settingsModel?.mode = selected
        UserDefaults.standard.set(mode.rawValue, forKey: "mode")
        resetInput()
        updateActivationTimer()
    }

    private static func layoutKey(_ preset: PadPreset) -> String {
        preset == .standard ? "topButtons" : "topButtons.\(preset.rawValue)"
    }

    private func setButtons(_ preset: PadPreset, _ selected: [PadAction]) {
        guard selected.count == preset.defaultButtons.count else { return }
        layouts[preset] = selected
        settingsModel?.layouts = layouts
        UserDefaults.standard.set(selected.map(\.rawValue), forKey: Self.layoutKey(preset))
        if mode == .controlPad { resetInput() }
    }

    private func setAutomaticPresets(_ enabled: Bool) {
        automaticPresets = enabled
        settingsModel?.automaticPresets = enabled
        UserDefaults.standard.set(!enabled, forKey: "automaticPresetsOff")
        if mode == .controlPad { resetInput() }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        right.state = edge == .right ? .on : .off
        left.state = edge == .left ? .on : .off
        right.isHidden = mode == .controlPad
        left.isHidden = mode == .controlPad
        modeToggle.title = mode == .controlPad ? "Switch to Volume Only" : "Switch to Control Pad"
        hapticToggle.state = haptics ? .on : .off
        clearVolume.isHidden = volumeMark == nil
        pause.title = paused ? "Resume" : "Pause"
        guard session != nil else { return }
        do {
            if mode == .volumeOnly {
                _ = try volume.currentOutput()
            }
            status.title = slideFailure ?? readyTitle
        } catch {
            cancelSlide(error, feedback: false)
        }
    }

    private var readyTitle: String {
        guard sawTouch else { return "Waiting for trackpad input" }
        if mode == .volumeOnly { return "Active" }
        return padActive ? "Control pad active" : "Hold Right Command"
    }

    @objc private func selectEdge(_ sender: NSMenuItem) {
        let selected: Edge = sender === left ? .left : .right
        guard edge != selected else { return }
        edge = selected
        UserDefaults.standard.set(edge.rawValue, forKey: "edge")
        resetInput()
    }

    @objc private func togglePause() {
        paused.toggle()
        if paused {
            stop()
            status.title = "Paused"
        } else {
            start()
        }
    }

    @objc private func willSleep(_ notification: Notification) {
        sleeping = true
        stop()
    }

    @objc private func didWake(_ notification: Notification) {
        sleeping = false
        start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        stop()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    private func start() {
        guard !paused, !sleeping, session == nil else { return }
        sawTouch = false
        slideFailure = nil
        let listener = Session(self)
        let outputChange: AudioObjectPropertyListenerBlock = { [weak listener] _, _ in
            MainActor.assumeIsolated {
                guard let listener, listener.app.session === listener,
                      case .audio = listener.app.output else { return }
                let error = SystemVolume.Failure.outputChanged
                listener.app.cancelSlide(error)
            }
        }
        do {
            try volume.observeOutputChanges(outputChange)
        } catch {
            status.title = error.localizedDescription
            return
        }
        outputListener = outputChange

        session = listener
        if let error = TEVStart(trackpadFrame, Unmanaged.passUnretained(listener).toOpaque()) {
            stop()
            status.title = "Input unavailable: \(String(cString: error))"
        } else {
            status.title = "Waiting for trackpad input"
            updateActivationTimer()
        }
    }

    private func updateActivationTimer() {
        activationTimer?.invalidate()
        activationTimer = nil
        refreshActivation()
        guard mode == .controlPad, session != nil else { return }
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshActivation() }
        }
        timer.tolerance = 0.01
        RunLoop.main.add(timer, forMode: .common)
        activationTimer = timer
    }

    private func refreshActivation() {
        let active = session != nil && mode == .controlPad && rightCommandIsDown()
        if active { pointerLock.hold() } else { pointerLock.release() }
        guard active != padActive else { return }
        padActive = active
        if !active { overlay.hideShortcuts() }
        if !active && mode == .controlPad && touching {
            pad.reset(waitForLift: true)
            output = nil
            playerAtTouch = nil
        }
        let name = active ? "Control pad active" : "Trackpad Edge Volume"
        item.button?.image = NSImage(systemSymbolName: active ? "command.circle.fill" : "speaker.wave.2",
                                     accessibilityDescription: name)
        item.button?.setAccessibilityLabel(name)
        item.button?.toolTip = name
        status.title = slideFailure ?? readyTitle
    }

    private func stop() {
        TEVStop()
        session = nil
        updateActivationTimer()
        overlay.hide()
        if let outputListener {
            volume.stopObservingOutputChanges(outputListener)
            self.outputListener = nil
        }
        resetInput()
    }

    private func resetInput() {
        overlay.hideShortcuts()
        gesture = EdgeGesture(edge: edge)
        if touching { gesture.reset() }
        pad.reset(waitForLift: touching)
        output = nil
        playerAtTouch = nil
        slideFailure = nil
    }

    fileprivate func receive(count: Int, id: Int32, x: Double, y: Double, held: Bool, now: Double) {
        guard count >= 0 else {
            touching = true
            resetInput()
            status.title = "Trackpad frame unreadable. Lift your finger and slide again."
            return
        }
        if mode == .controlPad { refreshActivation() }
        if mode == .controlPad && !touching && count == 1 && held {
            // Keep the displayed layout bound to this touch even if focus changes.
            presetAtTouch = automaticPresets
                ? PadPreset.active(for: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
                : .standard
            playerAtTouch = MediaApp.current
        }
        touching = count > 0
        if touching && !sawTouch {
            sawTouch = true
            status.title = readyTitle
        }

        do {
            if mode == .volumeOnly {
                try processRail(gesture.update(activeCount: count, id: id, x: x, y: y), rail: .volume, now: now)
                return
            }
            let event = pad.update(count: count, id: id, x: x, y: y, held: held, now: now)
            defer { if count == 0 { playerAtTouch = nil } }
            switch event {
            case .rail(let rail, let update):
                try processRail(update, rail: rail, now: now)
            case .buttonPreview(let index):
                guard padActive else { break }
                overlay.highlight(index, buttons: layouts[presetAtTouch] ?? presetAtTouch.defaultButtons,
                                  preset: presetAtTouch)
                if haptics { playTick(TEVTickLight) }
            case .button(let index):
                let buttons = layouts[presetAtTouch] ?? presetAtTouch.defaultButtons
                try perform(buttons[index], player: playerAtTouch)
            case .missionControl:
                try perform(.missionControl)
            case .seek(let distance):
                guard abs(distance) >= 0.008 else { break }
                try seekPlayback(Int((distance * 120).rounded()), in: playerAtTouch)
            case .cancelled:
                output = nil
                overlay.hideShortcuts()
            case .idle:
                break
            }
        } catch {
            cancelSlide(error)
        }
    }

    private func processRail(_ event: EdgeGestureUpdate, rail: PadRail, now: Double) throws {
        switch event {
        case .began:
            slideFailure = nil
            switch rail {
            case .volume:
                let device = try volume.currentOutput()
                output = .audio(device)
                target = device.level
                floor = 0
            case .brightness:
                let display = try ScreenBrightness.current()
                output = .display(display)
                target = display.level
                floor = min(target, 0.06)
            }
            tickedAt = target
            fineControl.reset(now: now)
            volumeMarkArmed = true
            written = target
            nextWrite = 0
            status.title = readyTitle
        case .moved(let deltaY):
            target = min(1, max(floor, target + fineControl.adjustedDelta(deltaY, now: now)))
            if now >= nextWrite {
                try flush(rail: rail, now: now)
                nextWrite = now + 1.0 / 60
            }
        case .ended:
            defer { output = nil }
            try flush(rail: rail, now: now)
        case .cancelled:
            output = nil
        case .idle:
            break
        }
    }

    private func tick(from old: Double, rail: PadRail, now: Double) {
        guard haptics, target != old else { return }
        if target == floor || target == 1 {
            playTick(TEVTickStrong)
        } else if rail == .volume, passedVolumeMark(from: old) {
            playTick(TEVTickStrong)
        } else if abs(target - tickedAt) >= 1.0 / 16, now - lastTick >= 0.03 {
            playTick(TEVTickLight)
        } else {
            return
        }
        tickedAt = target
        lastTick = now
    }

    private func passedVolumeMark(from old: Double) -> Bool {
        guard let mark = volumeMark else { return false }
        if abs(old - mark) >= 0.02 { volumeMarkArmed = true }
        guard volumeMarkArmed,
              (old < mark && target >= mark) || (old > mark && target <= mark) else { return false }
        volumeMarkArmed = false
        return true
    }

    private func flush(rail: PadRail, now: Double) throws {
        guard let output, target != written,
              abs(target - written) >= 0.002 || target == floor || target == 1 else { return }
        switch output {
        case .audio(let device):
            try volume.setLevel(target, for: device)
            overlay.level(.volume, target)
        case .display(let display):
            try ScreenBrightness.set(target, on: display)
            overlay.level(.brightness, target)
        }
        let previous = written
        written = target
        tick(from: previous, rail: rail, now: now)
    }

    private func seekPlayback(_ seconds: Int, in player: MediaApp?) throws {
        guard let player else { throw PadFailure.noPlayer }
        let playback = try PadActions.seek(seconds, in: player)
        let title = seconds > 0 ? "Seek forward" : "Seek back"
        let symbol = seconds > 0 ? "forward.fill" : "backward.fill"
        if player == .spotify {
            overlay.spotify(title, symbol: symbol, playback: playback)
        } else {
            overlay.flash(title, symbol: symbol)
        }
        slideFailure = nil
    }

    private func perform(_ action: PadAction, player: MediaApp? = nil) throws {
        slideFailure = nil
        switch action {
        case .notes: try PadActions.launch("com.apple.Notes")
        case .screenshot: try PadActions.launch("com.apple.screenshot.launcher")
        case .homeFolder: try PadActions.openFolder(.homeDirectory)
        case .downloadsFolder: try PadActions.openFolder(.downloadsDirectory)
        case .applicationsFolder: try PadActions.openFolder(.applicationDirectory)
        case .desktop: openMissionControl(desktop: true)
        case .playback:
            guard let app = player else { throw PadFailure.noPlayer }
            let playback = try PadActions.playPause(in: app)
            if app == .spotify {
                switch playback?.isPlaying {
                case true?: overlay.spotify("Playing", symbol: "play.fill", playback: playback)
                case false?: overlay.spotify("Paused", symbol: "pause.fill", playback: playback)
                case nil: overlay.spotify(action.title, symbol: action.symbol, playback: nil)
                }
                return
            }
        case .previousTrack, .nextTrack:
            let playback = try PadActions.skip(forward: action == .nextTrack)
            overlay.spotify(action.title, symbol: action.symbol, playback: playback)
            return
        case .seekBack, .seekForward:
            try seekPlayback(action == .seekForward ? 15 : -15, in: player)
            return
        case .mute:
            let muted = try volume.toggleMute()
            overlay.level(.volume, try volume.currentOutput().level, muted: muted)
            return
        case .missionControl: openMissionControl(desktop: false)
        case .off:
            overlay.hideShortcuts()
            return
        }
        overlay.flash(action.title, symbol: action.symbol)
    }

    private func openMissionControl(desktop: Bool) {
        Task {
            do { try await PadActions.missionControl(desktop: desktop) }
            catch { cancelSlide(error) }
        }
    }

    private func cancelSlide(_ error: Error, feedback: Bool = true) {
        resetInput()
        slideFailure = error.localizedDescription
        status.title = error.localizedDescription
        if feedback { overlay.flash(error.localizedDescription, symbol: "exclamationmark.circle") }
    }
}

@main
private struct VolumeMain {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = TrackpadVolumeApp()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
