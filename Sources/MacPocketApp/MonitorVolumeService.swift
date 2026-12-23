import AppKit
import Combine
import CoreAudio
import MacPocketCore

/// Volume keys for monitor speakers. macOS cannot change the volume of most monitors on HDMI or DisplayPort,
/// so when one of them is the sound output MacPocket answers the volume and mute keys itself over DDC/CI and
/// shows its own indicator (same style and position as the brightness indicator). Every other output stays
/// with macOS.
@MainActor
final class MonitorVolumeService: ObservableObject {
    static let shared = MonitorVolumeService()
    #if DEBUG
    private let moduleProbe = ModuleServiceProbe("MonitorVolumeService")
    #endif

    struct Settings: DefaultedSettings, Equatable {
        var keysEnabled = false
        static let storageKey = "MacPocket.monitorVolume.settings"
    }

    /// Who answers the volume keys for the current sound output.
    enum Route: Equatable {
        /// macOS controls this output (built-in speakers, headphones, USB, Bluetooth…).
        case system(name: String)
        /// A monitor speaker MacPocket controls over DDC.
        case monitor(Monitor)
        /// A monitor speaker neither macOS nor DDC can control.
        case unsupported(name: String)
        case none
    }

    struct Monitor: Equatable {
        let display: CGDirectDisplayID
        let name: String
        var state: MonitorVolumeState
        /// The monitor has its own DDC mute; otherwise mute is played as volume 0.
        let nativeMute: Bool
    }

    @Published var settings: Settings {
        didSet {
            guard settings != oldValue else { return }
            if let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: Settings.storageKey) }
            configureTap()
        }
    }
    @Published private(set) var route = Route.none
    @Published private(set) var tapActive = false
    @Published private(set) var detecting = false

    /// The monitor's registry entry and how to write to it. Values still waiting for a monitor that is gone are dropped.
    private var connection: (serviceID: UInt64, send: MonitorWriter.Send)? {
        didSet {
            if let old = oldValue?.serviceID, old != connection?.serviceID { writer.cancel(old) }
        }
    }
    private var maximum: UInt16 = 100
    private var keyTap: VolumeKeyTap?
    private var observers: [NSObjectProtocol] = []
    private var started = false
    private var detectionGeneration = UUID()
    private let audioObservers = AudioPropertyObservers()
    private var refreshAgain = false

    private let defaults: UserDefaults
    private let writer: MonitorWriter
    private var settingsObserver: AnyCancellable?

    /// `shared` in the app; tests pass their own preferences and writer.
    init(defaults: UserDefaults = .standard, writer: MonitorWriter = MonitorWriter()) {
        self.defaults = defaults
        self.writer = writer
        settings = Settings.stored(in: defaults, key: Settings.storageKey)
        // Follows Settings › Import and Reset, so the next change does not save the older copy over them. A new value
        // sets up or drops the key tap like one the person changed here.
        settingsObserver = DefaultsKeyObserver.shared.follow([Settings.storageKey], in: defaults, into: self, \.settings,
                                                             load: { Settings.stored(in: $0, key: Settings.storageKey) })
    }

    func start() {
        guard !started, PocketModule.audioOutput.isAvailable() else { return }
        started = true
        for selector in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDevices] {
            audioObservers.add(selector) { [weak self] _, _ in
                Task { @MainActor in await self?.refresh() }
            }
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                                object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.configureTap() }
        })
        Task { await refresh() }
    }

    func stopForModule() {
        started = false
        detectionGeneration = UUID()
        audioObservers.removeAll()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        keyTap?.stop()
        keyTap = nil
        connection = nil
        route = .none
        tapActive = false
    }

    // MARK: Routing

    func refresh() async {
        guard started else { return }
        if detecting { refreshAgain = true; return }
        detecting = true
        repeat {
            refreshAgain = false
            await detect()
        } while refreshAgain
        detecting = false
        configureTap()
    }

    private func detect() async {
        let generation = detectionGeneration
        guard started else { return }
        guard let outputID = AudioOutputSystem.defaultOutput,
              let device = AudioOutputSystem.outputDevices().first(where: { $0.objectID == outputID }) else {
            route = .none
            connection = nil
            return
        }
        guard MonitorVolumeRouting.controlsOutput(kind: device.kind, systemVolumeSettable: AudioOutputSystem.isVolumeSettable(outputID)) else {
            route = .system(name: device.name)
            connection = nil
            return
        }
        let screens = NSScreen.screens.compactMap { screen -> (id: UInt32, name: String)? in
            guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else { return nil }
            return (id, screen.localizedName)
        }
        guard DDCChannel.isAvailable, let display = MonitorVolumeRouting.display(forAudioDevice: device.name, screens: screens),
              let serviceID = DisplayMatcher.match([(id: display, vendor: CGDisplayVendorNumber(display), product: CGDisplayModelNumber(display),
                                                     serial: CGDisplaySerialNumber(display))], registry: DisplayRegistry.scan())[display] else {
            route = .unsupported(name: device.name)
            connection = nil
            return
        }
        // `connection` keeps its channel alive, so an unchanged monitor gets the same one back.
        guard let opened = DDCChannel.shared(registryID: serviceID) else {
            route = .unsupported(name: device.name)
            connection = nil
            return
        }
        connection = (serviceID, { await opened.send($0, value: $1) })
        // DDC reads block for ~50 ms per attempt: off the main thread.
        var reading = (await opened.fetch(.volume), await opened.fetch(.audioMute, attempts: 2))
        guard started, generation == detectionGeneration else { return }
        if reading.0 == nil {
            // Monitors drop the odd burst of transactions (often right after wake or a display change): one
            // more try.
            try? await Task.sleep(for: .seconds(1))
            guard started, generation == detectionGeneration else { return }
            reading = (await opened.fetch(.volume), await opened.fetch(.audioMute, attempts: 2))
        }
        guard started, generation == detectionGeneration else { return }
        guard let volume = reading.0, volume.maximum > 0 else {
            route = .unsupported(name: device.name)
            return
        }
        maximum = volume.maximum
        let nativeMute = MonitorVolumeRouting.muteState(fromReply: reading.1?.current)
        var state = MonitorVolumeState(level: Double(volume.current) / Double(volume.maximum), muted: nativeMute ?? false)
        // Keep an emulated mute across refreshes: the monitor itself only knows "volume 0".
        if nativeMute == nil, case .monitor(let previous) = route, previous.display == display, previous.state.muted, volume.current == 0 {
            state = previous.state
        }
        route = .monitor(Monitor(display: display, name: device.name, state: state, nativeMute: nativeMute != nil))
    }

    // MARK: Changing volume

    /// From the page's slider: sets the level and unmutes.
    func setLevel(_ level: Double) {
        guard case .monitor(var monitor) = route else { return }
        let wasMuted = monitor.state.muted
        monitor.state = MonitorVolumeState(level: level, muted: false)
        route = .monitor(monitor)
        write(monitor, muteChanged: wasMuted)
    }

    func toggleMute() {
        apply(.mute, fine: false, showIndicator: false)
    }

    private func apply(_ key: VolumeKey, fine: Bool, showIndicator: Bool) {
        guard case .monitor(var monitor) = route else { return }
        let wasMuted = monitor.state.muted
        monitor.state.apply(key, fine: fine)
        route = .monitor(monitor)
        write(monitor, muteChanged: wasMuted != monitor.state.muted)
        guard showIndicator else { return }
        let brightness = DisplayBrightnessService.Settings.stored(in: .standard,
                                                                                       key: DisplayBrightnessService.Settings.storageKey)
        guard brightness.showIndicator else { return }
        BrightnessIndicator.show(level: monitor.state.effectiveLevel, on: Self.displayUnderPointer() ?? monitor.display,
                                 position: brightness.indicatorPosition ?? .topRight, style: brightness.indicatorStyle ?? .modern,
                                 kind: .volume(muted: monitor.state.muted, name: monitor.name))
    }

    private func write(_ monitor: Monitor, muteChanged: Bool) {
        guard let connection else { return }
        if monitor.nativeMute, muteChanged {
            writer.write(.audioMute, value: monitor.state.muted ? 1 : 2, to: connection.serviceID, send: connection.send)
        }
        let fraction = min(1, max(0, monitor.nativeMute ? monitor.state.level : monitor.state.effectiveLevel))
        writer.write(.volume, value: UInt16((fraction * Double(maximum)).rounded()), to: connection.serviceID, send: connection.send)
    }

    private static func displayUnderPointer() -> CGDirectDisplayID? {
        let location = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(location, $0.frame, false) }
            .flatMap { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value }
    }

    // MARK: Keys

    private func configureTap() {
        let wanted = started && settings.keysEnabled && AXIsProcessTrusted()
        if wanted && keyTap == nil {
            keyTap = VolumeKeyTap { [weak self] key, fine in
                Task { @MainActor in self?.apply(key, fine: fine, showIndicator: true) }
            }
        } else if !wanted, let keyTap {
            keyTap.stop()
            self.keyTap = nil
        }
        if case .monitor = route { keyTap?.setActive(true) } else { keyTap?.setActive(false) }
        tapActive = keyTap?.isRunning == true
    }
}

/// The volume keys on top of a `KeyEventTap`. While a DDC monitor is the sound output it swallows the volume
/// and mute keys and hands them over with `onKey`; otherwise every key goes to macOS untouched.
final class VolumeKeyTap: @unchecked Sendable {
    private let lock = NSLock()
    private var active = false
    private var tap: KeyEventTap?
    private let onKey: @Sendable (VolumeKey, Bool) -> Void

    /// `onKey` gets the key and whether ⌥⇧ asked for fine steps. It is called on the tap thread.
    init(onKey: @escaping @Sendable (VolumeKey, Bool) -> Void) {
        self.onKey = onKey
        tap = KeyEventTap(name: "MacPocket volume keys") { [weak self] type, event in self?.handle(type, event) ?? true }
    }

    deinit { stop() }

    var isRunning: Bool { tap != nil }

    func setActive(_ active: Bool) { lock.withLock { self.active = active } }

    func stop() {
        tap?.stop()
        tap = nil
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        guard lock.withLock({ active }) else { return true }
        let key: VolumeKey
        let isDown: Bool
        switch type {
        case .keyDown, .keyUp:
            guard let decoded = VolumeKey(keyCode: event.getIntegerValueField(.keyboardEventKeycode)) else { return true }
            key = decoded
            isDown = type == .keyDown
        default:
            guard let ns = NSEvent(cgEvent: event), ns.type == .systemDefined,
                  let decoded = VolumeKey(systemDefinedSubtype: Int(ns.subtype.rawValue), data1: ns.data1) else { return true }
            key = decoded
            isDown = BrightnessKey.isSystemDefinedKeyDown(data1: ns.data1)
        }
        if isDown { onKey(key, event.flags.contains(.maskAlternate) && event.flags.contains(.maskShift)) }
        return false
    }
}

#if DEBUG
extension MonitorVolumeService {
    var moduleDiagnosticResources: [String: Int] { ["observers": observers.count + audioObservers.count, "tap": tapActive ? 1 : 0, "write": writer.pendingCount] }

    /// Stands in for detection: a monitor whose writes go to `send` instead of a real one.
    func diagnosticConnect(_ monitor: Monitor, serviceID: UInt64, send: @escaping MonitorWriter.Send) {
        connection = (serviceID, send)
        route = .monitor(monitor)
    }
}
#endif
