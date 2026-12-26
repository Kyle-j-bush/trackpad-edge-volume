import SwiftUI

@MainActor
final class PadSettingsModel: ObservableObject {
    @Published var mode: PadMode
    @Published var layouts: [PadPreset: [PadAction]]
    @Published var automaticPresets: Bool

    init(mode: PadMode, layouts: [PadPreset: [PadAction]], automaticPresets: Bool) {
        self.mode = mode
        self.layouts = layouts
        self.automaticPresets = automaticPresets
    }

    func buttons(for preset: PadPreset) -> [PadAction] {
        guard let buttons = layouts[preset], buttons.count == PadAction.defaults.count else {
            return preset.defaultButtons
        }
        return buttons
    }
}

struct PadSettings: View {
    @ObservedObject var model: PadSettingsModel
    let showSetup: () -> Void
    let modeChanged: (PadMode) -> Void
    let buttonsChanged: (PadPreset, [PadAction]) -> Void
    let automaticPresetsChanged: (Bool) -> Void
    @StateObject private var editState = EditState()

    private final class EditState: ObservableObject {
        @Published var isEditing = false
        @Published var preset = PadPreset.standard
    }

    private let ink = Color(red: 0.09, green: 0.17, blue: 0.19)
    private let quiet = Color(red: 0.26, green: 0.35, blue: 0.37)
    private let signal = Color(red: 0, green: 0.37, blue: 0.34)
    private let metal = Color(red: 0.78, green: 0.82, blue: 0.82)
    private let rim = Color(red: 0.45, green: 0.54, blue: 0.55)
    private let glass = Color(red: 0.90, green: 0.93, blue: 0.92)
    private let active = Color(red: 0.85, green: 0.94, blue: 0.91)

    var body: some View {
        VStack(spacing: 17) {
            HStack {
                Picker("Mode", selection: modeSelection) {
                    Text("Volume only").tag(PadMode.volumeOnly)
                    Text("Control pad").tag(PadMode.controlPad)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 235)
                Spacer()
                Label("On-device only", systemImage: "lock")
                    .font(.callout)
                    .foregroundStyle(quiet)
                Spacer()
                if model.mode == .controlPad {
                    Text("Hold to activate").foregroundStyle(quiet)
                    Label("Right Command", systemImage: "command")
                        .fontWeight(.semibold)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(glass, in: .rect(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(rim))
                } else {
                    Label("No key needed", systemImage: "hand.tap")
                        .foregroundStyle(quiet)
                        .padding(.vertical, 6)
                }
            }
            .padding(.horizontal, 26)

            trackpad.padding(.horizontal, 47)

            HStack {
                Picker("Layout", selection: $editState.preset) {
                    ForEach(PadPreset.allCases) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                .frame(width: 170)
                .help("Choose a layout to preview or customize")
                Toggle("Switch by app", isOn: Binding(get: { model.automaticPresets }, set: { value in
                    DispatchQueue.main.async { automaticPresetsChanged(value) }
                }))
                .help("When off, the control pad always uses the Default layout")
                Spacer()
                Button("Permissions…", action: showSetup)
                    .help("Allow control of QuickTime Player and Spotify")
                Button(editState.isEditing ? "Done" : "Customize buttons…") {
                    DispatchQueue.main.async { editState.isEditing.toggle() }
                }
            }
            .padding(.horizontal, 47)
        }
        .padding(.vertical, 23)
        .frame(width: 790)
        .foregroundStyle(ink)
        .background(Color(red: 0.98, green: 0.99, blue: 0.98))
    }

    var modeSelection: Binding<PadMode> {
        Binding(get: { model.mode }, set: { value in
            // AppKit-backed pickers can write while SwiftUI is updating the view.
            DispatchQueue.main.async { modeChanged(value) }
        })
    }

    private func buttonSelection(_ index: Int, for preset: PadPreset) -> Binding<PadAction> {
        Binding(get: { model.buttons(for: preset)[index] }, set: { value in
            DispatchQueue.main.async {
                var buttons = model.buttons(for: preset)
                buttons[index] = value
                buttonsChanged(preset, buttons)
            }
        })
    }

    private var trackpad: some View {
        let preset = editState.preset
        let buttons = model.buttons(for: preset)
        return VStack(spacing: 12) {
            HStack(spacing: 0) {
                ForEach(buttons.indices, id: \.self) { index in
                    if index != 0 { Divider().frame(height: 27) }
                    if editState.isEditing {
                        Picker("Button \(index + 1)", selection: buttonSelection(index, for: preset)) {
                            ForEach(PadAction.allCases) { action in
                                Label(action.title, systemImage: action.symbol).tag(action)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(maxWidth: .infinity)
                    } else {
                        VStack(spacing: 5) {
                            Image(systemName: buttons[index].symbol).foregroundStyle(quiet)
                            Text(buttons[index].title).font(.system(size: 11, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .frame(height: 46)
            .background(glass, in: .rect(cornerRadius: 8))

            HStack(spacing: 13) {
                rail("Brightness", icon: "sun.max", level: 0.35, highlighted: false)
                Spacer(minLength: 0)
                VStack(spacing: 5) {
                    ZStack(alignment: .top) {
                        Circle().strokeBorder(quiet, style: StrokeStyle(lineWidth: 1.3, dash: [4, 4]))
                        Circle().fill(signal).frame(width: 8, height: 8).offset(y: -2)
                        Image(systemName: "rectangle.3.group")
                            .font(.system(size: 23))
                            .foregroundStyle(quiet)
                            .frame(maxHeight: .infinity)
                    }
                    .frame(width: 77, height: 77)
                    .accessibilityHidden(true)
                    Text("Draw a circle").font(.system(size: 14, weight: .semibold))
                    Text("Mission Control").font(.caption).foregroundStyle(quiet)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                rail("Volume", icon: "speaker.wave.2", level: 0.58, highlighted: true)
            }
            .frame(height: 145)

            HStack {
                Image(systemName: "chevron.left").accessibilityHidden(true)
                Spacer()
                Text("Scrub in QuickTime or Spotify").font(.callout)
                Spacer()
                Image(systemName: "chevron.right").accessibilityHidden(true)
            }
            .foregroundStyle(quiet)
            .padding(.horizontal, 14)
            .frame(height: 35)
            .background(glass, in: .rect(cornerRadius: 8))
        }
        .padding(17)
        .background {
            RoundedRectangle(cornerRadius: 22)
                .fill(metal)
                .shadow(color: ink.opacity(0.17), radius: 2, y: 3)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 22).strokeBorder(rim)
            RoundedRectangle(cornerRadius: 18).strokeBorder(glass, lineWidth: 1.5).padding(3)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Physical trackpad layout")
    }

    private func rail(_ title: String, icon: String, level: Double, highlighted: Bool) -> some View {
        let railInk = highlighted ? signal : quiet
        return VStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 18)).accessibilityHidden(true)
            Text(title).font(.system(size: 11, weight: .semibold))
            ZStack(alignment: .top) {
                Capsule().fill(railInk.opacity(0.26)).frame(width: 5)
                VStack(spacing: 0) {
                    ForEach(0..<5) { index in
                        Rectangle().fill(railInk.opacity(0.5)).frame(width: 6, height: 1)
                        if index < 4 { Spacer(minLength: 0) }
                    }
                }
                .padding(.vertical, 3)
                .offset(x: 11)
                Capsule().fill(railInk).frame(width: 20, height: 7).offset(y: (1 - level) * 68)
            }
            .frame(height: 75)
            .accessibilityHidden(true)
        }
        .foregroundStyle(railInk)
        .frame(width: 87, height: 145)
        .background(highlighted ? active : glass, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(rim.opacity(0.6)))
        .accessibilityElement(children: .combine)
    }
}
