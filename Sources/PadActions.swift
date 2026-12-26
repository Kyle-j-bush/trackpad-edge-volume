import AppKit
import CoreGraphics
import CoreServices
import Darwin

enum PadFailure: LocalizedError {
    case brightnessUnavailable, noPlayer
    case notRunning(MediaApp), needsAccess(MediaApp), accessDenied(MediaApp), nothingOpen(MediaApp)

    var errorDescription: String? {
        switch self {
        case .brightnessUnavailable: "Built-in brightness is unavailable"
        case .noPlayer: "Open Spotify, or bring QuickTime Player to the front"
        case .notRunning(let app): "Open \(app.name) first"
        case .needsAccess(let app): "Allow \(app.name), then try again"
        case .accessDenied(let app): "Allow \(app.name) in System Settings > Privacy & Security > Automation"
        case .nothingOpen(let app): app == .spotify ? "Play something in Spotify first" : "Open a video in QuickTime Player"
        }
    }
}
enum MediaApp: String {
    case quickTime = "com.apple.QuickTimePlayerX", spotify = "com.spotify.client"

    var name: String { self == .quickTime ? "QuickTime Player" : "Spotify" }

    @MainActor var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: rawValue).isEmpty
    }

    /// QuickTime when it's in front, otherwise Spotify if it's open.
    @MainActor static var current: Self? {
        if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == quickTime.rawValue { return .quickTime }
        return spotify.isRunning ? .spotify : nil
    }

    /// Waits for the person to answer when `ask` is true, so don't ask on the main thread.
    nonisolated func access(ask: Bool) -> OSStatus {
        let target = NSAppleEventDescriptor(bundleIdentifier: rawValue)
        return AEDeterminePermissionToAutomateTarget(
            target.aeDesc, AEEventClass(typeWildCard), AEEventID(typeWildCard), ask)
    }

    func requestAccess() async {
        _ = await Task.detached { access(ask: true) }.value
    }
}

@MainActor
enum ScreenBrightness {
    struct Display {
        let id: CGDirectDisplayID
        let level: Double
    }

    private typealias Read = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Write = @convention(c) (CGDirectDisplayID, Float) -> Int32

    // shortcut: Apple's private DisplayServices may change; remove this control if the calls stop working.
    private static let framework = dlopen(
        "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY | RTLD_LOCAL)
    private static let read = framework.flatMap { dlsym($0, "DisplayServicesGetBrightness") }
        .map { unsafeBitCast($0, to: Read.self) }
    private static let write = framework.flatMap { dlsym($0, "DisplayServicesSetBrightness") }
        .map { unsafeBitCast($0, to: Write.self) }

    static func current() throws -> Display {
        var count: UInt32 = 0
        guard let read, write != nil, CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else {
            throw PadFailure.brightnessUnavailable
        }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success,
              let id = displays.prefix(Int(count)).first(where: {
                  CGDisplayIsBuiltin($0) != 0 && CGDisplayIsActive($0) != 0
              }) else { throw PadFailure.brightnessUnavailable }
        var value: Float = 0
        guard read(id, &value) == 0, value.isFinite else { throw PadFailure.brightnessUnavailable }
        return Display(id: id, level: Double(min(max(value, 0), 1)))
    }

    static func set(_ level: Double, on display: Display) throws {
        guard let write, level.isFinite, CGDisplayIsBuiltin(display.id) != 0,
              CGDisplayIsActive(display.id) != 0,
              write(display.id, Float(min(max(level, 0), 1))) == 0 else {
            throw PadFailure.brightnessUnavailable
        }
    }
}

@MainActor
enum PadActions {
    static func launch(_ identifier: String) throws {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier),
              NSWorkspace.shared.open(url) else { throw CocoaError(.fileNoSuchFile) }
    }

    static func missionControl(desktop: Bool) async throws {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.exposelauncher") else {
            throw CocoaError(.fileNoSuchFile)
        }
        // macOS kills this app if its executable is run directly, so open it as an app.
        let options = NSWorkspace.OpenConfiguration()
        // shortcut: Mission Control's desktop argument is undocumented; use a system API if Apple exposes one.
        options.arguments = desktop ? ["1"] : []
        options.createsNewApplicationInstance = true  // Otherwise the argument can be ignored.
        _ = try await NSWorkspace.shared.openApplication(at: app, configuration: options)
    }

    static func openQuickTimeForSetup() async throws {
        if MediaApp.quickTime.isRunning { return }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: MediaApp.quickTime.rawValue) else {
            throw PadFailure.notRunning(.quickTime)
        }
        let options = NSWorkspace.OpenConfiguration()
        options.activates = false
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: options)
    }

    private static func run(_ command: String, in app: MediaApp) throws {
        guard app.isRunning else { throw PadFailure.notRunning(app) }
        switch app.access(ask: false) {
        case noErr: break
        case OSStatus(errAEEventWouldRequireUserConsent):
            Task { await app.requestAccess() }
            throw PadFailure.needsAccess(app)
        default: throw PadFailure.accessDenied(app)
        }
        var error: NSDictionary?
        guard NSAppleScript(source: script(command, for: app))?
            .executeAndReturnError(&error).booleanValue == true else { throw PadFailure.nothingOpen(app) }
    }

    static func script(_ command: String, for app: MediaApp) -> String {
        let body = app == .spotify ? command : """
            if not (exists document 1) then return false
            tell document 1
                \(command)
            end tell
            """
        return """
            with timeout of 2 seconds
                tell application id "\(app.rawValue)"
                    \(body)
                    return true
                end tell
            end timeout
            """
    }

    static let quickTimePlayPause = """
        if playing then
            pause
        else
            play
        end if
        """

    static func seekCommand(_ seconds: Int, for app: MediaApp) -> String {
        switch app {
        case .quickTime: """
            set nextTime to (current time) + (\(seconds))
            if nextTime < 0 then set nextTime to 0
            if nextTime > duration then set nextTime to duration
            set current time to nextTime
            """
        case .spotify: """
            if player state is stopped then return false
            -- Spotify gives the length in milliseconds, but the position in seconds.
            set lastTime to (duration of current track) / 1000 - 1
            set nextTime to (player position) + (\(seconds))
            if nextTime > lastTime then set nextTime to lastTime
            if nextTime < 0 then set nextTime to 0
            set player position to nextTime
            """
        }
    }

    static func playPause() throws {
        guard let app = MediaApp.current else { throw PadFailure.noPlayer }
        try run(app == .spotify ? "playpause" : quickTimePlayPause, in: app)
    }

    static func skip(forward: Bool) throws {
        try run(forward ? "next track" : "previous track", in: .spotify)
    }

    static func seek(_ delta: Double, in app: MediaApp) throws {
        guard MediaApp.current == app else { throw PadFailure.noPlayer }
        let seconds = Int((min(max(delta, -1), 1) * 120).rounded())
        guard seconds != 0 else { return }
        try run(seekCommand(seconds, for: app), in: app)
    }
}