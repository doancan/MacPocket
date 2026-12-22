import AppKit
import Combine
import CoreAudio
import MacPocketCore
import MacPocketUI

/// Ses Çıkışı › Mikrofon: mutes the default input device from a global shortcut, the page, the menu bar indicator or
/// Shortcuts. Part of the Ses Çıkışı module: the mute exists only while the module runs, and stopping the module,
/// quitting or the next launch after a crash puts every device back (`MicrophoneMuteController`).
@MainActor
final class MicrophoneMuteService: ObservableObject {
    static let shared = MicrophoneMuteService()
    static let restoreMarkerKey = "MacPocket.microphone.pendingRestore"

    @Published var settings: MicrophoneMuteSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save(to: defaults)
            registerShortcut()
            updateIndicator()
        }
    }
    @Published private(set) var muted = false
    @Published private(set) var inputName: String?
    @Published private(set) var moduleRunning = false
    var recordingShortcut = false { didSet { registerShortcut() } }

    private let defaults: UserDefaults
    private var settingsObserver: AnyCancellable?
    private let controller: MicrophoneMuteController
    private lazy var hotKey = PocketGlobalHotKey(owner: .microphone) { [weak self] in self?.toggle() }
    private let systemObservers = AudioPropertyObservers()
    /// After the module stops with a disconnected device still muted: put it back when it returns.
    private let pendingObservers = AudioPropertyObservers()
    /// Mute and volume of the current default input, rebound when the default changes.
    private let deviceObservers = AudioPropertyObservers()
    private var indicator: MicrophoneMuteIndicator?

    /// `shared` in the app; tests pass their own preferences.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        settings = MicrophoneMuteSettings.load(from: defaults)
        controller = MicrophoneMuteController(access: MicrophoneInputSystem(), defaults: defaults, markerKey: Self.restoreMarkerKey)
        // Follows Settings › Import and Reset, so the next change does not save the older copy over them.
        settingsObserver = DefaultsKeyObserver.shared.follow([MicrophoneMuteSettings.storageKey], in: defaults, into: self, \.settings,
                                                             load: MicrophoneMuteSettings.load(from:))
    }

    /// Unmutes what a crashed or killed run left muted. Runs at launch, whatever the module's state.
    static func recoverAfterCrash(defaults: UserDefaults = .standard) {
        guard defaults.data(forKey: restoreMarkerKey) != nil else { return }
        MicrophoneMuteController.recover(access: MicrophoneInputSystem(), defaults: defaults, markerKey: restoreMarkerKey)
    }

    func start() {
        guard !moduleRunning else { return }
        moduleRunning = true
        pendingObservers.removeAll()
        systemObservers.add(kAudioHardwarePropertyDefaultInputDevice) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.defaultInputChanged() }
        }
        systemObservers.add(kAudioHardwarePropertyDevices) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.devicesChanged() }
        }
        observeCurrentDevice()
        registerShortcut()
    }

    func stopForModule() {
        guard moduleRunning else { return }
        moduleRunning = false
        hotKey.unregister()
        systemObservers.removeAll()
        deviceObservers.removeAll()
        controller.release()
        sync()
        followPendingRestore()
    }

    /// macOS gives a returning device its last mute or volume, so a device unplugged while muted is watched for until
    /// it is back, even with the module off.
    private func followPendingRestore() {
        guard controller.hasPendingRestore else { return }
        pendingObservers.add(kAudioHardwarePropertyDevices) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, !self.moduleRunning else { return }
                self.controller.devicesChanged()
                if !self.controller.hasPendingRestore { self.pendingObservers.removeAll() }
            }
        }
    }

    /// Returns what happened; nil while the module is off.
    @discardableResult
    func toggle() -> MicrophoneMuteController.Outcome? {
        guard moduleRunning else { return nil }
        let outcome = controller.toggle()
        present(outcome)
        return outcome
    }

    private func registerShortcut() {
        if let shortcut = settings.shortcut, moduleRunning, !recordingShortcut { hotKey.register(shortcut) } else { hotKey.unregister() }
    }

    private func observeCurrentDevice() {
        deviceObservers.removeAll()
        let device = MicrophoneInputSystem.defaultInputID
        inputName = device.flatMap(MicrophoneInputSystem.name(of:))
        guard let device else { return }
        for selector in [kAudioDevicePropertyMute, kAudioDevicePropertyVolumeScalar] {
            deviceObservers.add(selector, object: device, scope: kAudioDevicePropertyScopeInput, element: kAudioObjectPropertyElementWildcard) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.deviceControlsChanged() }
            }
        }
    }

    private func defaultInputChanged() {
        guard moduleRunning else { return }
        observeCurrentDevice()
        if let outcome = controller.defaultInputChanged() { present(outcome) } else { sync() }
    }

    private func devicesChanged() {
        guard moduleRunning else { return }
        controller.devicesChanged()
        sync()
    }

    /// Someone else may have unmuted the device (System Settings, its own button): then it is theirs.
    private func deviceControlsChanged() {
        guard moduleRunning, muted else { return }
        controller.reconcile()
        sync()
    }

    private func present(_ outcome: MicrophoneMuteController.Outcome) {
        sync()
        let name = inputName ?? String(localized: "Mikrofon")
        switch outcome {
        case .muted:
            PocketToast.show(String(localized: "\(name) sessize alındı"), symbol: "mic.slash.fill")
        case .unmuted:
            PocketToast.show(String(localized: "\(name) yeniden açık"), symbol: "mic.fill")
        case .alreadyMuted:
            PocketToast.show(String(localized: "\(name) zaten sessizde"), symbol: "mic.slash")
        case .restorePending:
            PocketToast.show(String(localized: "Mikrofon henüz eski haline dönmedi; MacPocket yeniden deneyecek"), symbol: "mic.badge.xmark")
        case .noInput:
            PocketToast.show(String(localized: "Ses girişi bulunamadı"), symbol: "mic.slash")
        case .failed:
            PocketToast.show(String(localized: "\(name) sessize alınamadı; mikrofon açık"), symbol: "exclamationmark.triangle.fill")
        }
    }

    private func sync() {
        if muted != controller.engaged { muted = controller.engaged }
        updateIndicator()
    }

    private func updateIndicator() {
        let wanted = moduleRunning && muted && settings.showsMenuBarIndicator
        if wanted, indicator == nil {
            indicator = MicrophoneMuteIndicator { [weak self] in self?.toggle() }
        } else if !wanted {
            indicator?.remove()
            indicator = nil
        }
    }

    #if DEBUG
    var moduleDiagnosticResources: [String: Int] {
        ["listeners": systemObservers.count + deviceObservers.count, "hotKey": hotKey.registered == nil ? 0 : 1,
         "indicator": indicator == nil ? 0 : 1, "pendingRestore": controller.hasPendingRestore ? 1 : 0,
         "pendingListeners": pendingObservers.count]
    }
    #endif
}

/// The small menu bar item shown while the microphone is muted. A separate status item: the stats bar is untouched.
/// Clicking it unmutes.
@MainActor
private final class MicrophoneMuteIndicator: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let action: @MainActor () -> Void

    init(action: @escaping @MainActor () -> Void) {
        self.action = action
        super.init()
        // Unnamed items share position names ("Item-N") with the Stats Bar's, which can be hidden while active-only
        // or alert-only; macOS restores that hidden state by name.
        item.isVisible = true
        guard let button = item.button else { return }
        let image = NSImage(systemSymbolName: "mic.slash.fill", accessibilityDescription: String(localized: "Mikrofon sessizde"))
        image?.isTemplate = true
        button.image = image
        button.toolTip = String(localized: "Mikrofon sessizde. Açmak için tıkla.")
        button.setAccessibilityLabel(String(localized: "Mikrofon sessizde, açmak için tıkla"))
        button.target = self
        button.action = #selector(clicked)
    }

    @objc private func clicked() { action() }

    func remove() { NSStatusBar.system.removeStatusItem(item) }
}
