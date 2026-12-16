import Foundation

/// Settings of Ses Çıkışı › Mikrofon. Nothing happens until the person records a shortcut or presses the button.
public struct MicrophoneMuteSettings: DefaultedSettings, Equatable, Sendable {
    public var shortcut: KeyCombo?
    /// A small menu bar item, shown only while the microphone is muted. On by default: it never appears until the
    /// person mutes, and a muted microphone is easy to forget.
    public var showsMenuBarIndicator = true
    public static let storageKey = "MacPocket.microphone.settings"

    public init() {}

    public static func load(from defaults: UserDefaults) -> MicrophoneMuteSettings {
        defaults.data(forKey: storageKey).flatMap(decodeKeepingStoredValues(from:)) ?? MicrophoneMuteSettings()
    }

    public func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.storageKey) }
    }
}

/// The input-scope controls of one audio device, addressed by its UID (stable across reconnections).
public protocol MicrophoneInputAccess {
    func defaultInputUID() -> String?
    func isPresent(_ uid: String) -> Bool
    /// The device's mute value, or nil when it has no settable input mute control.
    func mute(of uid: String) -> Bool?
    func setMute(_ muted: Bool, of uid: String) -> Bool
    /// The settable input volume controls (element → 0…1); empty when there are none.
    func volumes(of uid: String) -> [UInt32: Float]
    func setVolume(_ value: Float, element: UInt32, of uid: String) -> Bool
}

/// What a mute changed on one device, kept until it is put back. Stored in defaults before the device is touched,
/// so a crash or a kill still leaves enough to restore at the next launch.
public struct MicrophoneMuteEntry: Codable, Equatable, Sendable {
    public struct Level: Codable, Equatable, Sendable {
        public let element: UInt32
        public let value: Float
    }

    public enum Change: Codable, Equatable, Sendable {
        /// The device's mute control was set; `wasMuted` is its value before.
        case mute(wasMuted: Bool)
        /// The device has no mute control: its input volume was set to 0. The exact previous levels.
        case volume([Level])
    }

    public let uid: String
    public let change: Change
}

/// Mutes the default input device and puts everything back. Pure over `MicrophoneInputAccess`, so the Core Audio
/// layer stays a thin wrapper. A value someone else changed after the mute (System Settings, the device's own
/// button) is theirs: it is never overwritten by a restore.
@MainActor
public final class MicrophoneMuteController {
    public enum Outcome: Equatable, Sendable {
        case muted(uid: String)
        case unmuted
        /// The device was already muted (or its input volume at zero) by someone else: nothing to hold or restore.
        case alreadyMuted(uid: String)
        /// A device could not be put back yet (it refused, or it is disconnected); it is tried again when it returns
        /// and at the next launch.
        case restorePending
        case noInput
        /// The device refused both its mute control and its volume, or did not read back.
        case failed(uid: String)
    }

    /// Volume levels at or below this read as silent: Core Audio converts through decibels and rarely returns 0.
    static let silentLevel: Float = 0.0001
    /// Entries of disconnected devices are kept (macOS restores a device's last mute and volume when it returns),
    /// but not without limit.
    static let entryLimit = 16

    public private(set) var engaged = false
    private var entries: [MicrophoneMuteEntry]
    /// Devices this mute changed since the last release. An entry left by an earlier mute, of a device that stays
    /// disconnected, is still restored when the device returns, but does not make every later unmute look pending.
    private var changedSinceRelease: Set<String> = []
    private let access: any MicrophoneInputAccess
    private let defaults: UserDefaults
    private let markerKey: String

    public init(access: any MicrophoneInputAccess, defaults: UserDefaults, markerKey: String) {
        self.access = access
        self.defaults = defaults
        self.markerKey = markerKey
        entries = Self.loadEntries(defaults, markerKey)
    }

    public func toggle() -> Outcome { engaged ? release() : engage() }

    /// Mutes the default input device.
    public func engage() -> Outcome {
        // A mute that ended without a release (unmuted elsewhere, or it failed) no longer owns what it changed.
        if !engaged { changedSinceRelease = [] }
        guard let uid = access.defaultInputUID() else { return .noInput }
        switch mute(uid) {
        case .held:
            engaged = true
            return .muted(uid: uid)
        case .alreadySilent:
            return .alreadyMuted(uid: uid)
        case .failed:
            engaged = false
            restoreAll()
            return .failed(uid: uid)
        }
    }

    /// Puts every changed device back. `.restorePending` when a device this mute changed, or one that is connected,
    /// could not be put back yet.
    @discardableResult
    public func release() -> Outcome {
        engaged = false
        restoreAll()
        let changed = changedSinceRelease
        changedSinceRelease = []
        guard !entries.contains(where: { changed.contains($0.uid) || access.isPresent($0.uid) }) else { return .restorePending }
        // A device muted by someone else stays muted: the page must not say the microphone is on.
        if let uid = access.defaultInputUID(), isSilent(uid) { return .alreadyMuted(uid: uid) }
        return .unmuted
    }

    /// Whether a device still waits for its values to be put back.
    public var hasPendingRestore: Bool { !entries.isEmpty }

    /// The default input changed: the old device is restored and, while engaged, the new one is muted.
    /// Returns nil when nothing was engaged.
    public func defaultInputChanged() -> Outcome? {
        let current = access.defaultInputUID()
        entries.removeAll { $0.uid != current && restore($0) }
        save()
        guard engaged else { return nil }
        guard let current else { return .noInput }
        // A device that is already silent stays muted without being held.
        if mute(current) != .failed { return .muted(uid: current) }
        // A microphone that stays live must not look muted.
        release()
        return .failed(uid: current)
    }

    /// A device was connected or removed: a device that returned gets its values back unless the mute holds it.
    public func devicesChanged() {
        let held = engaged ? access.defaultInputUID() : nil
        entries.removeAll { $0.uid != held && access.isPresent($0.uid) && restore($0) }
        save()
    }

    /// Checks the held device after one of its controls changed. Returns false when someone else unmuted it:
    /// the mute then lets go of that device and stops being engaged.
    @discardableResult
    public func reconcile() -> Bool {
        guard engaged, let uid = access.defaultInputUID() else { return engaged }
        if let entry = entries.first(where: { $0.uid == uid }) {
            guard !isOurs(entry) else { return true }
            entries.removeAll { $0.uid == uid }
            save()
        } else if isSilent(uid) {
            return true
        }
        engaged = false
        restoreAll()
        return false
    }

    /// Restores what a previous run left muted (it crashed or was killed), before anything else touches the input.
    public static func recover(access: any MicrophoneInputAccess, defaults: UserDefaults, markerKey: String) {
        let controller = MicrophoneMuteController(access: access, defaults: defaults, markerKey: markerKey)
        controller.restoreAll()
    }

    // MARK: Mechanics

    private enum MuteResult { case held, alreadySilent, failed }

    private func mute(_ uid: String) -> MuteResult {
        if let existing = entries.first(where: { $0.uid == uid }) {
            // Already holding this device (a restore was refused earlier): its original values are on record.
            if isOurs(existing) { return .held }
            entries.removeAll { $0.uid == uid }
        }
        // Muted by someone else: holding it would only "restore" it to muted, while the page said it was on again.
        if isSilent(uid) { return .alreadySilent }
        if access.mute(of: uid) != nil {
            record(.init(uid: uid, change: .mute(wasMuted: false)))
            if access.setMute(true, of: uid), access.mute(of: uid) == true { return .held }
            entries.removeAll { $0.uid == uid }
            save()
        }
        let levels = access.volumes(of: uid)
        guard !levels.isEmpty else { return .failed }
        let entry = MicrophoneMuteEntry(uid: uid, change: .volume(levels.sorted { $0.key < $1.key }.map { .init(element: $0.key, value: $0.value) }))
        record(entry)
        let set = levels.keys.sorted().allSatisfy { access.setVolume(0, element: $0, of: uid) }
        if set, isOurs(entry) { return .held }
        if restore(entry) { entries.removeAll { $0.uid == uid } }
        save()
        return .failed
    }

    /// Muted through its control, or (without one) every input volume at zero.
    private func isSilent(_ uid: String) -> Bool {
        if let muted = access.mute(of: uid) { return muted }
        let levels = access.volumes(of: uid)
        return !levels.isEmpty && levels.values.allSatisfy { $0 <= Self.silentLevel }
    }

    private func record(_ entry: MicrophoneMuteEntry) {
        changedSinceRelease.insert(entry.uid)
        entries.removeAll { $0.uid == entry.uid }
        entries.append(entry)
        if entries.count > Self.entryLimit { entries.removeFirst(entries.count - Self.entryLimit) }
        save()
    }

    private func restoreAll() {
        entries.removeAll { restore($0) }
        save()
    }

    /// True when the value still is what the mute set.
    private func isOurs(_ entry: MicrophoneMuteEntry) -> Bool {
        switch entry.change {
        case .mute:
            return access.mute(of: entry.uid) == true
        case .volume(let levels):
            let now = access.volumes(of: entry.uid)
            return levels.allSatisfy { level in now[level.element].map { $0 <= Self.silentLevel } ?? false }
        }
    }

    /// True when the entry is settled: the original is back, or someone else changed the value since. False keeps
    /// the record (the device is away or refused) so a later restore or the next launch tries again.
    private func restore(_ entry: MicrophoneMuteEntry) -> Bool {
        guard access.isPresent(entry.uid) else { return false }
        guard isOurs(entry) else { return true }
        switch entry.change {
        case .mute(let wasMuted):
            return access.setMute(wasMuted, of: entry.uid) && access.mute(of: entry.uid) == wasMuted
        case .volume(let levels):
            let set = levels.allSatisfy { access.setVolume($0.value, element: $0.element, of: entry.uid) }
            let now = access.volumes(of: entry.uid)
            return set && levels.allSatisfy { level in now[level.element].map { abs($0 - level.value) < 0.01 } ?? true }
        }
    }

    private func save() {
        if entries.isEmpty {
            defaults.removeObject(forKey: markerKey)
        } else if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: markerKey)
        }
    }

    private static func loadEntries(_ defaults: UserDefaults, _ key: String) -> [MicrophoneMuteEntry] {
        guard let data = defaults.data(forKey: key), data.count <= 65_536,
              let entries = try? JSONDecoder().decode([MicrophoneMuteEntry].self, from: data) else { return [] }
        return Array(entries.suffix(entryLimit))
    }
}
