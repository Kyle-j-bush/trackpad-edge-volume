import AudioToolbox
import CoreAudio
import Foundation

/// Reads and writes the volume of the current default output device.
struct SystemVolume {
    /// An output pinned at the start of a gesture. Fetch a fresh one for every gesture.
    struct Output {
        /// 0-1, as it was when the output was read.
        let level: Double
        let deviceID: AudioDeviceID
    }

    enum Failure: LocalizedError, Equatable {
        case noOutput
        case noSoftwareVolume
        case noSoftwareMute
        case outputChanged
        case invalidLevel
        case coreAudio(action: String, status: OSStatus)

        var errorDescription: String? {
            switch self {
            case .noOutput:
                return "No sound output is available"
            case .noSoftwareVolume:
                return "This output has no software volume"
            case .noSoftwareMute:
                return "This output has no software mute"
            case .outputChanged:
                return "The sound output changed. Lift your finger and slide again"
            case .invalidLevel:
                return "The volume level is not a valid number"
            case let .coreAudio(action, status):
                return "Could not \(action) (Core Audio error \(status))"
            }
        }
    }

    func currentOutput() throws -> Output {
        let deviceID = try defaultDeviceID()
        try requireWritableVolume(deviceID)

        var address = Self.volumeAddress
        var level = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        try check(AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &level),
                  "read the volume")
        guard level.isFinite else { throw Failure.invalidLevel }
        return Output(level: min(max(Double(level), 0), 1), deviceID: deviceID)
    }

    /// Clamps to 0-1. Throws `outputChanged` without writing if `output` is no longer the default.
    func setLevel(_ level: Double, for output: Output) throws {
        guard level.isFinite else { throw Failure.invalidLevel }
        var value = Float32(min(max(level, 0), 1))
        var address = Self.volumeAddress

        guard try defaultDeviceID() == output.deviceID else { throw Failure.outputChanged }
        // The write targets the pinned device, so a later route change can't redirect it.
        try check(AudioObjectSetPropertyData(output.deviceID, &address, 0, nil,
                                             UInt32(MemoryLayout<Float32>.size), &value),
                  "change the volume")
    }

    func toggleMute() throws -> Bool {
        let device = try defaultDeviceID()
        var address = Self.volumeAddress
        address.mSelector = kAudioDevicePropertyMute
        guard AudioObjectHasProperty(device, &address) else { throw Failure.noSoftwareMute }
        var writable = DarwinBoolean(false)
        try check(AudioObjectIsPropertySettable(device, &address, &writable), "check mute")
        guard writable.boolValue else { throw Failure.noSoftwareMute }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        try check(AudioObjectGetPropertyData(device, &address, 0, nil, &size, &muted), "read mute")
        muted = muted == 0 ? 1 : 0
        guard try defaultDeviceID() == device else { throw Failure.outputChanged }
        try check(AudioObjectSetPropertyData(device, &address, 0, nil, size, &muted), "change mute")
        return muted != 0
    }

    func observeOutputChanges(_ callback: @escaping AudioObjectPropertyListenerBlock) throws {
        var address = Self.outputAddress
        try check(AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject),
                                                       &address, .main, callback),
                  "watch for sound output changes")
    }

    func stopObservingOutputChanges(_ callback: @escaping AudioObjectPropertyListenerBlock) {
        var address = Self.outputAddress
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject),
                                               &address, .main, callback)
    }

    // The virtual main volume keeps the balance between channels.
    private static let volumeAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain)

    private static let outputAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)

    private func defaultDeviceID() throws -> AudioDeviceID {
        var address = Self.outputAddress
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        try check(AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                             0, nil, &size, &deviceID),
                  "find the sound output")
        guard deviceID != kAudioObjectUnknown else { throw Failure.noOutput }
        return deviceID
    }

    private func requireWritableVolume(_ deviceID: AudioDeviceID) throws {
        var address = Self.volumeAddress
        guard AudioObjectHasProperty(deviceID, &address) else { throw Failure.noSoftwareVolume }
        var writable = DarwinBoolean(false)
        try check(AudioObjectIsPropertySettable(deviceID, &address, &writable),
                  "check the volume control")
        guard writable.boolValue else { throw Failure.noSoftwareVolume }
    }

    private func check(_ status: OSStatus, _ action: String) throws {
        guard status == noErr else { throw Failure.coreAudio(action: action, status: status) }
    }
}
