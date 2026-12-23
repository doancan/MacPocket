import AppKit
import Combine
import IOKit
import IOKit.hidsystem
import MacPocketCore

/// A connected pointing device, as the HID event system reports it.
struct PointerDevice: Identifiable, Equatable, Sendable {
    enum Kind: Sendable { case mouse, trackpad }
    let id: UInt64
    let name: String
    let kind: Kind
    let accelerationKey: String
}

/// Reads the HID event system's pointing services. No entitlement is needed to read; per-service writes of the
/// acceleration keys are accepted for mouse services (measured on macOS 27). Trackpad services refuse every speed
/// and acceleration key without an Apple entitlement, so MacPocket never writes to them.
@MainActor enum PointerHID {
    static let trackpadAccelerationType = "HIDTrackpadAcceleration"
    private static let mouseAccelerationKey = "HIDMouseAcceleration"
    private static let pointerAccelerationTypeKey = "HIDPointerAccelerationType"
    private static let genericDesktopPage: UInt32 = 0x01, mouseUsage: UInt32 = 0x02

    static func devices(client: IOHIDEventSystemClient) -> [PointerDevice] {
        guard let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] else { return [] }
        return services.compactMap(device).sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }

    /// The kind is decided by the acceleration type the service declares: Magic Mouse is also a multitouch device
    /// but uses mouse acceleration, so it counts as a mouse, never as a trackpad.
    private static func device(_ service: IOHIDServiceClient) -> PointerDevice? {
        guard let id = (IOHIDServiceClientGetRegistryID(service) as? NSNumber)?.uint64Value else { return nil }
        let type = IOHIDServiceClientCopyProperty(service, pointerAccelerationTypeKey as CFString) as? String
        let name = (IOHIDServiceClientCopyProperty(service, kIOHIDProductKey as CFString) as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if type == trackpadAccelerationType {
            return PointerDevice(id: id, name: name.flatMap { $0.isEmpty ? nil : $0 } ?? String(localized: "Dahili trackpad"),
                                 kind: .trackpad, accelerationKey: trackpadAccelerationType)
        }
        guard IOHIDServiceClientConformsTo(service, genericDesktopPage, mouseUsage) != 0 else { return nil }
        return PointerDevice(id: id, name: name.flatMap { $0.isEmpty ? nil : $0 } ?? String(localized: "Fare"),
                             kind: .mouse, accelerationKey: type ?? mouseAccelerationKey)
    }

    static func service(_ id: UInt64, client: IOHIDEventSystemClient) -> IOHIDServiceClient? {
        (IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient])?
            .first { (IOHIDServiceClientGetRegistryID($0) as? NSNumber)?.uint64Value == id }
    }
}

/// `PointerPropertyAccess` over IOHIDServiceClient, limited to mouse services: the mouse tool never touches a
/// trackpad.
@MainActor final class MousePointerHIDAccess: PointerPropertyAccess {
    private var madeClient = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
    private var madeAtGrant = BluetoothPermission.shared.grants

    /// As `PointerDeviceMonitor.reconnect`: a Bluetooth mouse may appear only to a client made after the grant, so
    /// a grant since the client was made replaces it, before anything reads through it.
    private var client: IOHIDEventSystemClient {
        if madeAtGrant != BluetoothPermission.shared.grants {
            madeClient = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
            madeAtGrant = BluetoothPermission.shared.grants
        }
        return madeClient
    }

    func pointerServices() -> [PointerService] {
        PointerHID.devices(client: client).filter { $0.kind == .mouse }
            .map { PointerService(id: $0.id, name: $0.name, accelerationKey: $0.accelerationKey) }
    }

    func value(forKey key: String, service: UInt64) -> Int? {
        PointerHID.service(service, client: client).flatMap { IOHIDServiceClientCopyProperty($0, key as CFString) as? Int }
    }

    func setValue(_ value: Int, forKey key: String, service: UInt64) -> Bool {
        guard let service = PointerHID.service(service, client: client) else { return false }
        return IOHIDServiceClientSetProperty(service, key as CFString, value as CFNumber)
    }

    func systemValue(forKey key: String) -> Int? {
        IOHIDEventSystemClientCopyProperty(client, key as CFString) as? Int
    }
}

/// The connected mice and trackpads, kept current while someone is interested (a page on screen, a running
/// module). Hardware notifications come from the I/O Registry; nothing polls while idle.
@MainActor final class PointerDeviceMonitor: ObservableObject {
    static let shared = PointerDeviceMonitor()
    @Published private(set) var devices: [PointerDevice] = []
    private var client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
    private let observation = TrackpadHardwareObservation(matching: ["IOHIDEventService"])
    private var interested: Set<ObjectIdentifier> = []
    private var changeHandlers: [ObjectIdentifier: @MainActor () -> Void] = [:]

    private init() {
        // A Bluetooth mouse may appear only once MacPocket may use Bluetooth.
        BluetoothPermission.shared.onGrant { [weak self] in self?.reconnect() }
    }

    var mice: [PointerDevice] { devices.filter { $0.kind == .mouse } }
    var trackpads: [PointerDevice] { devices.filter { $0.kind == .trackpad } }

    /// `onChange` runs after the device list changed and after wake, so an owner can re-apply its settings.
    func retain(_ owner: AnyObject, onChange: (@MainActor () -> Void)? = nil) {
        let key = ObjectIdentifier(owner)
        interested.insert(key)
        changeHandlers[key] = onChange
        if interested.count == 1 {
            observation.start { [weak self] _ in self?.refresh(notify: true) }
        }
        refresh(notify: false)
    }

    func release(_ owner: AnyObject) {
        let key = ObjectIdentifier(owner)
        interested.remove(key)
        changeHandlers[key] = nil
        if interested.isEmpty { observation.stop() }
    }

    /// After a permission grant: a new client, as the old one may keep the list it was allowed to see when made.
    func reconnect() {
        client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        refresh(notify: true)
    }

    func refresh(notify: Bool) {
        let next = PointerHID.devices(client: client)
        if next != devices { devices = next }
        guard notify else { return }
        for handler in changeHandlers.values { handler() }
    }

#if DEBUG
    var diagnosticResources: [String: Int] { ["owners": interested.count].merging(observation.diagnosticResources) { $1 } }
#endif
}

/// Mouse pointer speed and acceleration, part of the Fare Kaydırma ve İmleç module. Writes only while the module
/// runs and the switch is on; every other path restores the system's values.
@MainActor final class MousePointerService: ObservableObject {
    static let shared = MousePointerService()
    static let settingsKey = "MacPocket.mousePointer.settings"
    static let restoreMarkerKey = "MacPocket.mousePointer.pendingRestore"

    @Published var settings: PointerSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save(to: defaults, key: Self.settingsKey)
            apply()
        }
    }
    @Published private(set) var outcome: PointerController.Outcome = .idle
    private(set) var moduleRunning = false
    private let defaults: UserDefaults
    private var settingsObserver: AnyCancellable?
    private let access: any PointerPropertyAccess
    private let controller: PointerController
    private let monitor: PointerDeviceMonitor?

    init(defaults: UserDefaults = .standard, access: (any PointerPropertyAccess)? = nil, monitor: PointerDeviceMonitor? = .shared) {
        self.defaults = defaults
        self.monitor = monitor
        let access = access ?? MousePointerHIDAccess()
        self.access = access
        settings = PointerSettings.load(from: defaults, key: Self.settingsKey)
        controller = PointerController(access: access, defaults: defaults, markerKey: Self.restoreMarkerKey)
        // Follows Settings › Import and Reset, so the next change does not save the older copy over them.
        settingsObserver = DefaultsKeyObserver.shared.follow([Self.settingsKey], in: defaults, into: self, \.settings,
                                                             load: { PointerSettings.load(from: $0, key: MousePointerService.settingsKey) })
    }

    /// Restores what a crashed or killed run left changed. Runs at launch, whatever the module's state.
    static func recoverAfterCrash(defaults: UserDefaults = .standard) {
        guard defaults.data(forKey: restoreMarkerKey) != nil else { return }
        PointerController.recover(access: MousePointerHIDAccess(), defaults: defaults, markerKey: restoreMarkerKey)
    }

    func start() {
        guard !moduleRunning else { return }
        moduleRunning = true
        monitor?.retain(self) { [weak self] in self?.apply() }
        apply()
    }

    func stopForModule() {
        guard moduleRunning else { return }
        moduleRunning = false
        monitor?.release(self)
        controller.restore()
        outcome = .idle
    }

    /// The speed the system uses now; the slider starts there.
    var systemSpeed: Double? {
        access.systemValue(forKey: "HIDMouseAcceleration").map(PointerSettings.speed(fromFixed:))
    }

    func retry() { apply() }

    private func apply() {
        guard moduleRunning else { return }
        outcome = controller.apply(settings)
    }

#if DEBUG
    var moduleDiagnosticResources: [String: Int] {
        ["running": moduleRunning ? 1 : 0, "pendingRestore": defaults.data(forKey: Self.restoreMarkerKey) == nil ? 0 : 1]
    }
#endif
}
