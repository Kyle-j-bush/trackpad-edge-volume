import AppKit
import SwiftUI

@MainActor
private final class OverlayModel: ObservableObject {
    enum Content {
        case shortcuts([PadAction], Int)
        case note(String, String)
        case level(PadRail, Double, muted: Bool)

        // Levels sit at the top right, where macOS shows its own.
        var isLevel: Bool { if case .level = self { true } else { false } }
        var size: NSSize { isLevel ? NSSize(width: 316, height: 92) : NSSize(width: 520, height: 76) }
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
            case .shortcuts(let actions, let selected):
                HStack(spacing: 3) {
                    ForEach(actions.indices, id: \.self) { index in
                        let action = actions[index]
                        VStack(spacing: 5) {
                            Image(systemName: action.symbol).font(.system(size: 16, weight: .medium))
                            Text(action.title).font(.system(size: 11, weight: .medium)).lineLimit(1)
                        }
                        .frame(width: 90, height: 47)
                        .foregroundStyle(selected == index ? Color.white : Color.primary)
                        .background(selected == index ? accent : Color.clear, in: .rect(cornerRadius: 13))
                    }
                }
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
    func highlight(_ index: Int, buttons: [PadAction]) {
        hideTimer?.invalidate()
        hideTimer = nil
        show(.shortcuts(buttons, index))
    }

    /// Leaves a running confirmation or level popup to finish.
    func hideShortcuts() {
        if hideTimer == nil { panel.orderOut(nil) }
    }

    func flash(_ label: String, symbol: String) {
        show(.note(label, symbol))
        hideSoon()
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

    private func hideSoon() {
        if let hideTimer {
            hideTimer.fireDate = Date(timeIntervalSinceNow: 1.1)
            return
        }
        let timer = Timer(timeInterval: 1.1, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }
        RunLoop.main.add(timer, forMode: .common)
        hideTimer = timer
    }

    private func show(_ content: OverlayModel.Content) {
        let moved = content.isLevel != model.content.isLevel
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