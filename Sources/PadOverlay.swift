import AppKit
import SwiftUI

@MainActor
private final class OverlayModel: ObservableObject {
    enum Content {
        case shortcuts([PadAction], Int, PadPreset)
        case note(String, String)
        case level(PadRail, Double, muted: Bool)
        case spotify(String, String, SpotifyPlayback?)

        // Levels sit at the top right, where macOS shows its own.
        var isLevel: Bool { if case .level = self { true } else { false } }
        var size: NSSize {
            switch self {
            case .shortcuts: NSSize(width: 520, height: 96)
            case .level: NSSize(width: 316, height: 92)
            case .spotify: NSSize(width: 350, height: 136)
            default: NSSize(width: 520, height: 76)
            }
        }
    }

    @Published var content: Content = .note("", "")
}

/// Glass, darkened so white text stays readable over a bright window.
private struct DarkGlass<S: Shape>: ViewModifier {
    let shape: S

    func body(content: Content) -> some View {
        content.background(Color.black.opacity(0.5), in: shape).glassEffect(.regular, in: shape)
    }
}

private struct OverlayView: View {
    @ObservedObject var model: OverlayModel
    private let accent = Color(red: 0.04, green: 0.48, blue: 0.42)

    var body: some View {
        Group {
            switch model.content {
            case .shortcuts(let actions, let selected, let preset):
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(preset.title).fontWeight(.semibold)
                        Spacer()
                        Text("Lift to choose").foregroundStyle(Color.white.opacity(0.72))
                    }
                    .font(.system(size: 11))
                    .padding(.horizontal, 9)
                    .padding(.top, 4)

                    HStack(spacing: 3) {
                        ForEach(actions.indices, id: \.self) { index in
                            let action = actions[index]
                            VStack(spacing: 5) {
                                Image(systemName: action.symbol).font(.system(size: 16, weight: .medium))
                                Text(action.title).font(.system(size: 11, weight: .medium)).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 47)
                            .background(selected == index ? accent : Color.clear, in: .rect(cornerRadius: 13))
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                .foregroundStyle(.white)
                .frame(width: 474)
                .padding(5)
                .modifier(DarkGlass(shape: RoundedRectangle(cornerRadius: 18)))
            case .note(let label, let symbol):
                HStack(spacing: 10) {
                    Image(systemName: symbol).font(.system(size: 17, weight: .medium))
                    Text(label).lineLimit(1)
                }
                .font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 17)
                .frame(height: 44)
                .modifier(DarkGlass(shape: Capsule()))
            case .level(let rail, let value, let muted):
                level(rail, muted ? 0 : value, muted: muted)
            case .spotify(let action, let symbol, let playback):
                SpotifyFeedback(action: action, symbol: symbol, playback: playback)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func level(_ rail: PadRail, _ value: Double, muted: Bool) -> some View {
        let isVolume = rail == .volume
        let width = 200.0
        return VStack(alignment: .leading, spacing: 9) {
            Text(isVolume ? "Volume" : "Brightness").font(.system(size: 13, weight: .semibold))
            HStack(spacing: 9) {
                Image(systemName: isVolume ? (muted ? "speaker.slash.fill" : "speaker.fill") : "sun.min.fill")
                    .frame(width: 18)
                Capsule().fill(Color.white.opacity(0.25))
                    .overlay(alignment: .leading) {
                        Rectangle().fill(Color.white).frame(width: width * value)
                    }
                    .clipShape(.capsule)
                    .frame(width: width, height: 6)
                Image(systemName: isVolume ? "speaker.wave.3.fill" : "sun.max.fill").frame(width: 22)
            }
            .font(.system(size: 13))
        }
        .padding(.horizontal, 15)
        .frame(height: 68)
        .modifier(DarkGlass(shape: RoundedRectangle(cornerRadius: 22)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isVolume ? "Volume" : "Brightness")
        .accessibilityValue(muted ? "Muted" : "\(Int((value * 100).rounded()))%")
    }
}

private struct SpotifyFeedback: View {
    let action: String
    let symbol: String
    let playback: SpotifyPlayback?
    private let green = Color(red: 0.27, green: 0.89, blue: 0.52)
    private let secondary = Color.white.opacity(0.72)

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 20, height: 20)
                    .background(green, in: .circle)
                    .accessibilityHidden(true)
                Text("Spotify").fontWeight(.semibold)
                Spacer()
                Text(action).foregroundStyle(secondary)
            }
            .font(.system(size: 11))

            if let playback {
                VStack(alignment: .leading, spacing: 2) {
                    Text(playback.title).font(.system(size: 16, weight: .semibold))
                    if !playback.artist.isEmpty {
                        Text(playback.artist).font(.system(size: 12)).foregroundStyle(secondary)
                    }
                }
                .lineLimit(1)

                if playback.duration > 0 {
                    HStack(spacing: 8) {
                        Text(timeLabel(playback.elapsed))
                        ProgressView(value: Double(playback.elapsed), total: Double(playback.duration))
                            .tint(green)
                            .accessibilityHidden(true)
                        Text(timeLabel(playback.duration))
                    }
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(secondary)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Track position")
                    .accessibilityValue("\(timeLabel(playback.elapsed)) of \(timeLabel(playback.duration))")
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 15)
        .padding(.vertical, 12)
        .frame(width: 326)
        .modifier(DarkGlass(shape: RoundedRectangle(cornerRadius: 20)))
        .accessibilityElement(children: .combine)
    }

    private func timeLabel(_ seconds: Int) -> String {
        "\(seconds / 60):" + String(format: "%02d", seconds % 60)
    }
}

@MainActor
final class PadOverlay {
    private let model = OverlayModel()
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: true)
    private var hideTimer: Timer?

    init() {
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.isExcludedFromWindowsMenu = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        let view = NSHostingView(rootView: OverlayView(model: model))
        view.sizingOptions = []
        panel.contentView = view
    }

    /// Shows the strip while a finger is on the top edge.
    func highlight(_ index: Int, buttons: [PadAction], preset: PadPreset) {
        hideTimer?.invalidate()
        hideTimer = nil
        show(.shortcuts(buttons, index, preset))
    }

    /// Leaves a running confirmation or level popup to finish.
    func hideShortcuts() {
        if hideTimer == nil { panel.orderOut(nil) }
    }

    func flash(_ label: String, symbol: String) {
        show(.note(label, symbol))
        hideSoon()
    }

    func spotify(_ action: String, symbol: String, playback: SpotifyPlayback?) {
        show(.spotify(action, symbol, playback))
        hideSoon(after: 2.8)
    }

    func level(_ rail: PadRail, _ value: Double, muted: Bool = false) {
        show(.level(rail, value, muted: muted))
        hideSoon()
    }

    func hide() {
        hideTimer?.invalidate()
        hideTimer = nil
        panel.orderOut(nil)
    }

    private func hideSoon(after seconds: TimeInterval = 1.1) {
        if let hideTimer {
            hideTimer.fireDate = Date(timeIntervalSinceNow: seconds)
            return
        }
        let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }
        RunLoop.main.add(timer, forMode: .common)
        hideTimer = timer
    }

    private func show(_ content: OverlayModel.Content) {
        let moved = content.size != model.content.size
        model.content = content
        guard moved || !panel.isVisible, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let area = screen.visibleFrame, size = content.size
        let origin = content.isLevel
            ? NSPoint(x: area.maxX - size.width, y: area.maxY - size.height)
            : NSPoint(x: area.midX - size.width / 2, y: area.minY + 30)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.orderFrontRegardless()
    }
}
