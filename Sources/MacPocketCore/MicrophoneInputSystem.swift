import CoreAudio
import Foundation

/// The default input device's mute and volume through Core Audio, input scope. A thin wrapper: every decision is in
/// `MicrophoneMuteController`.
public struct MicrophoneInputSystem: MicrophoneInputAccess {
    /// Main element plus the first channels: devices without a main volume control expose one per channel.
    private static let volumeElements: [UInt32] = [kAudioObjectPropertyElementMain] + Array(1...8)

    public init() {}

    public static var defaultInputID: AudioObjectID? {
        var address = Self.address(kAudioHardwarePropertyDefaultInputDevice, scope: kAudioObjectPropertyScopeGlobal)
        var id = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr, id != 0 else { return nil }
        return id
    }

    /// The device's display name, for the page and the on-screen message.
    public static func name(of id: AudioObjectID) -> String? {
        string(id, kAudioObjectPropertyName)
    }

    public func defaultInputUID() -> String? {
        Self.defaultInputID.flatMap { Self.string($0, kAudioDevicePropertyDeviceUID) }
    }

    public func isPresent(_ uid: String) -> Bool { Self.device(uid) != nil }

    public func mute(of uid: String) -> Bool? {
        guard let id = Self.device(uid) else { return nil }
        var address = Self.address(kAudioDevicePropertyMute)
        guard Self.isSettable(id, &address) else { return nil }
        var value = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value != 0
    }

    public func setMute(_ muted: Bool, of uid: String) -> Bool {
        guard let id = Self.device(uid) else { return false }
        var address = Self.address(kAudioDevicePropertyMute)
        var value = UInt32(muted ? 1 : 0)
        return AudioObjectSetPropertyData(id, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }

    public func volumes(of uid: String) -> [UInt32: Float] {
        guard let id = Self.device(uid) else { return [:] }
        var levels: [UInt32: Float] = [:]
        for element in Self.volumeElements {
            var address = Self.address(kAudioDevicePropertyVolumeScalar, element: element)
            guard Self.isSettable(id, &address) else { continue }
            var value = Float32(0)
            var size = UInt32(MemoryLayout<Float32>.size)
            guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { continue }
            levels[element] = value
            // A main control governs the whole device; the channel controls then follow it.
            if element == kAudioObjectPropertyElementMain { break }
        }
        return levels
    }

    public func setVolume(_ value: Float, element: UInt32, of uid: String) -> Bool {
        guard let id = Self.device(uid) else { return false }
        var address = Self.address(kAudioDevicePropertyVolumeScalar, element: element)
        var level = Float32(min(max(value, 0), 1))
        return AudioObjectSetPropertyData(id, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &level) == noErr
    }

    // MARK: Helpers

    private static func address(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeInput,
                                element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    private static func isSettable(_ id: AudioObjectID, _ address: inout AudioObjectPropertyAddress) -> Bool {
        var settable = DarwinBoolean(false)
        return AudioObjectHasProperty(id, &address) && AudioObjectIsPropertySettable(id, &address, &settable) == noErr && settable.boolValue
    }

    private static func device(_ uid: String) -> AudioObjectID? {
        var address = Self.address(kAudioHardwarePropertyTranslateUIDToDevice, scope: kAudioObjectPropertyScopeGlobal)
        var cfUID = uid as CFString
        var id = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = withUnsafeMutablePointer(to: &cfUID) { pointer in
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<CFString>.size), pointer, &size, &id)
        }
        return status == noErr && id != kAudioObjectUnknown ? id : nil
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = Self.address(selector, scope: kAudioObjectPropertyScopeGlobal)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }
}
