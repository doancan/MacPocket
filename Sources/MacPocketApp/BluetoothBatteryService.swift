import AppKit
import Combine
import IOKit
import MacPocketCore
import UserNotifications

/// Battery levels of connected Bluetooth accessories. The I/O Registry gives Magic keyboards, trackpads and
/// mice live (cheap, read every minute); `system_profiler` gives names, kinds and AirPods' left/right/case
/// (slower, read when the set of accessories changes and every ten minutes). Reading needs no Bluetooth permission;
/// connecting or disconnecting an accessory does (asked on the first click).
@MainActor
final class BluetoothBatteryService: NSObject, ObservableObject {
    static let shared = BluetoothBatteryService()

    /// Where a read gets its numbers. Tests pass readers they can hold back to order overlapping reads.
    struct Sources {
        var registry: @MainActor () async -> [String: RegistryBattery]
        var profiler: @MainActor () async -> Data?
        var logitech: @MainActor () async -> LogitechBatteryReader.Outcome

        static let live = Sources(
            registry: { await Task.detached { BluetoothBatteryService.registryLevels() }.value },
            profiler: { await BluetoothBatteryService.systemProfiler() },
            logitech: { await LogitechBatteryReader.read() })
    }
    #if DEBUG
    private let moduleProbe = ModuleServiceProbe("BluetoothBatteryService")
    #endif
    private(set) var moduleRunning = false

    typealias Settings = BluetoothBatterySettings

    @Published private(set) var devices: [BluetoothBatteryDevice] = []
    @Published private(set) var loading = false
    @Published private(set) var updatedAt: Date?
    /// Bluetooth is turned off, as of the last profiler run: an empty list then means that, not "nothing connected".
    @Published private(set) var turnedOff = false
    /// A Logitech device is connected but its battery needs Input Monitoring.
    @Published private(set) var logitechNeedsPermission = false
    /// Paired accessories that are not connected now (from the same profiler read).
    @Published private(set) var paired: [BluetoothPairedDevice] = []
    /// Addresses being connected or disconnected.
    @Published private(set) var switching: Set<String> = []
    /// Why the last connect or disconnect failed; cleared by the next one.
    @Published private(set) var connectionFailure: String?
    /// The only stored copy of the alert, its threshold and the hidden accessories; the Stats Bar edits it.
    @Published var settings: Settings {
        didSet {
            guard settings != oldValue else { return }
            if let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: Settings.storageKey) }
            // Turning the alert on starts afresh: a device reported earlier may have been charged while it was off.
            // Other changes (threshold, hiding) keep what was already reported.
            if settings.lowBatteryAlerts && !oldValue.lowBatteryAlerts {
                alerts = LowBatteryAlerts()
                Task { _ = await PocketAlertNotifier.requestAuthorization() }
            }
        }
    }

    private var profiled: [BluetoothBatteryDevice] = []
    /// Names of paired devices the profiler lists as not connected; they name accessories on their cable.
    private var pairedNames: [String: (name: String, kind: BluetoothBatteryDevice.Kind)] = [:]
    private var profiledAt: Date?
    private var knownAddresses: Set<String> = []
    private var alerts = LowBatteryAlerts()
    /// A forced or on-demand refresh asked for while another one was running; it runs right after.
    private var pendingRefresh = BluetoothPendingRefresh()
    private var logitech: [LogitechReading] = []
    private var logitechAt: Date?
    /// HID++ names the profiler didn't list at the last check.
    private var unmatchedLogitechNames: Set<String> = []
    private var refreshGeneration = UUID()
    private var timer: Timer?
    /// Test hook: called whenever a `refresh` call ends, on every path (skipped, queued, stale or finished), so a test
    /// can wait for the end of a read and whatever it chains next instead of guessing at scheduling.
    var onRefreshFinished: (@MainActor () -> Void)?
    private let defaults: UserDefaults
    private let sources: Sources
    private var settingsObserver: AnyCancellable?

    init(defaults: UserDefaults = .standard, sources: Sources = .live) {
        self.defaults = defaults
        self.sources = sources
        settings = Self.storedSettings(in: defaults)
        super.init()
        // Follows Settings › Import and Reset, so the next change does not save the older copy over them.
        settingsObserver = DefaultsKeyObserver.shared.follow([Settings.storageKey], in: defaults, into: self, \.settings,
                                                             load: Self.storedSettings(in:))
    }

    private static func storedSettings(in defaults: UserDefaults) -> Settings {
        defaults.data(forKey: Settings.storageKey).flatMap { try? JSONDecoder().decode(Settings.self, from: $0) } ?? Settings()
    }

    /// Stops reading and lets go of the last readings; the next start reads the accessories again. Settings and the
    /// alert state (which accessories were already reported low) stay.
    func stopForModule() {
        moduleRunning = false
        timer?.invalidate()
        timer = nil
        refreshGeneration = UUID()
        loading = false
        devices = []
        paired = []
        switching = []
        connectionFailure = nil
        updatedAt = nil
        profiled = []
        profiledAt = nil
        logitech = []
        logitechAt = nil
        unmatchedLogitechNames = []
        pendingRefresh = BluetoothPendingRefresh()
    }

    func start() {
        guard !moduleRunning, PocketModule.bluetoothBattery.isAvailable(in: defaults) else { return }
        moduleRunning = true
        guard timer == nil else { return }
        Task { await refresh() }
        let timer = Timer(timeInterval: BluetoothRefreshSchedule.interval, repeats: true) { [weak self] _ in Task { @MainActor in await self?.refresh() } }
        timer.tolerance = 15
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// `onDemand`: someone opened the list, so the profiler's accessories (AirPods, Logitech) are re-read when
    /// older than a minute.
    func refresh(forceProfile: Bool = false, onDemand: Bool = false) async {
        defer { onRefreshFinished?() }
        guard moduleRunning else { return }
        guard !loading else {
            pendingRefresh.add(forceProfile: forceProfile, onDemand: onDemand)
            return
        }
        let generation = refreshGeneration
        await read(forceProfile: forceProfile, onDemand: onDemand)
        // The queue now belongs to the read that replaced this one, if the module was restarted meanwhile.
        if generation == refreshGeneration, let next = pendingRefresh.take() {
            await read(forceProfile: next.forceProfile, onDemand: next.onDemand)
        }
    }

    private func read(forceProfile: Bool, onDemand: Bool) async {
        guard moduleRunning else { return }
        let generation = refreshGeneration
        loading = true
        // A read cut off by a restart must not clear the flag of the one that replaced it.
        defer { if generation == refreshGeneration { loading = false } }
        let registry = await sources.registry()
        guard moduleRunning, generation == refreshGeneration else { return }
        let addresses = Set(registry.keys)
        // Re-read the (slow) profiler when the set of accessories changes, not every minute a cabled one is
        // missing from it; sooner while it lists accessories the registry can't see.
        let unregistered = profiled.contains { registry[$0.address] == nil }
        var profiledNow = false
        if BluetoothRefreshSchedule.profilerDue(lastProfile: profiledAt, now: Date(), addressesChanged: addresses != knownAddresses,
                                                forced: forceProfile, hasUnregisteredDevices: unregistered, onDemand: onDemand) {
            guard await readProfiler(addresses: addresses, generation: generation) else { return }
            profiledNow = true
        }
        if BluetoothRefreshSchedule.logitechDue(lastRead: logitechAt, needsPermission: logitechNeedsPermission, forced: forceProfile, now: Date()) {
            let result = await sources.logitech()
            guard moduleRunning, generation == refreshGeneration else { return }
            switch result {
            case .readings(let probes):
                logitech = BluetoothBatteryParser.keepingLastReadings(probes, previous: logitech)
                logitechNeedsPermission = false
                // A device that answered neither now nor before is asked again on the next refresh.
                logitechAt = logitech.count < probes.count ? nil : Date()
            case .notPermitted:
                logitech = []
                logitechNeedsPermission = true
                logitechAt = Date()
            case .none:
                logitech = []
                logitechNeedsPermission = false
                logitechAt = Date()
            case .unavailable:
                // A device stopped answering mid-read: the last readings stay and the next refresh tries again.
                logitechAt = nil
            }
        }
        // A Logitech device that connected since the last profile would get a "logitech:" ID until the profiler
        // lists it, and then its address: hiding, pinning and alerts would split between the two. Re-read the
        // profiler once for each new such name (one it never lists is not asked about again).
        let unmatched = BluetoothBatteryParser.unmatchedLogitechNames(in: profiled, logitech: logitech)
        if !profiledNow, !unmatched.subtracting(unmatchedLogitechNames).isEmpty {
            guard await readProfiler(addresses: addresses, generation: generation) else { return }
        }
        unmatchedLogitechNames = BluetoothBatteryParser.unmatchedLogitechNames(in: profiled, logitech: logitech)
        guard moduleRunning, generation == refreshGeneration else { return }
        devices = BluetoothBatteryParser.merge(BluetoothBatteryParser.merge(profiled, registry: registry, pairedNames: pairedNames), logitech: logitech)
        updatedAt = Date()
        if settings.lowBatteryAlerts { notify(alerts.evaluate(devices, settings: settings)) }
    }

    /// Reads `system_profiler`; false when the module stopped or a newer refresh began meanwhile.
    private func readProfiler(addresses: Set<String>, generation: UUID) async -> Bool {
        guard let data = await sources.profiler() else {
            guard moduleRunning, generation == refreshGeneration else { return false }
            // Count a failed run as an attempt, so a profiler that keeps failing is retried on the normal schedule
            // instead of on every one-minute refresh; the last good reading stays.
            profiledAt = Date()
            knownAddresses = addresses
            return true
        }
        guard moduleRunning, generation == refreshGeneration else { return false }
        profiled = BluetoothBatteryParser.connectedDevices(fromSystemProfiler: data)
        turnedOff = BluetoothBatteryParser.isTurnedOff(fromSystemProfiler: data)
        paired = BluetoothBatteryParser.pairedDevices(fromSystemProfiler: data)
        pairedNames = BluetoothBatteryParser.pairedNames(fromSystemProfiler: data)
        profiledAt = Date()
        knownAddresses = addresses
        return true
    }

    func openBluetoothSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") else { return }
        NSWorkspace.shared.open(url)
    }

    /// Whether `device` is a Bluetooth connection MacPocket can close: the profiler listed it (a cabled keyboard or
    /// a Logitech receiver is not).
    func canDisconnect(_ device: BluetoothBatteryDevice) -> Bool {
        profiled.contains { $0.address == device.address }
    }

    /// Connects or disconnects a paired accessory, then re-reads the list.
    func setConnected(_ connected: Bool, address: String, name: String) async {
        guard moduleRunning, !switching.contains(address) else { return }
        switching.insert(address)
        connectionFailure = nil
        let result = await BluetoothConnector.setConnected(connected, address: address, limit: BluetoothConnector.answerLimit)
        switching.remove(address)
        guard moduleRunning else { return }
        if case .failure(let failure) = result {
            connectionFailure = Self.message(for: failure, connecting: connected, name: name)
        }
        await refresh(forceProfile: true)
    }

    private static func message(for failure: BluetoothConnector.Failure, connecting: Bool, name: String) -> String {
        switch failure {
        case .notPaired:
            String(localized: "\(name) artık eşleşmiş değil. Sistem Ayarları › Bluetooth’tan yeniden eşleştir.")
        case .notPermitted:
            String(localized: "MacPocket’in Bluetooth izni yok. Sistem Ayarları › Gizlilik ve Güvenlik › Bluetooth’tan izin ver.")
        case .failed, .timedOut:
            connecting
                ? String(localized: "\(name) bağlanamadı. Açık ve yakında olduğundan, başka bir aygıta bağlı olmadığından emin ol.")
                : String(localized: "\(name) bağlantısı kesilemedi. Yenileyip tekrar dene.")
        }
    }

    /// Shows macOS's prompt. While the permission is missing every refresh asks again
    /// (`BluetoothRefreshSchedule.logitechDue`), so a grant in System Settings shows up within a minute.
    func requestLogitechAccess() {
        LogitechBatteryReader.requestAccess()
        Task { await refresh(forceProfile: true) }
    }

    /// Hides or shows an accessory in the menu bar value, the lowest-battery pick and the notifications.
    func setHidden(_ hidden: Bool, _ device: BluetoothDeviceReference) {
        settings.setHidden(hidden, device)
    }

    // MARK: Menu bar

    /// Whether the settings saved by earlier versions asked for the standalone menu bar item, which the
    /// Bluetooth module of the menu bar configuration replaces.
    static func legacyMenuBarItemRequested(_ defaults: UserDefaults = .standard) -> Bool {
        guard let data = defaults.data(forKey: Settings.storageKey),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return object["showInMenuBar"] as? Bool == true
    }

    private func notify(_ due: [BluetoothBatteryDevice]) {
        guard PocketAlertNotifier.isAvailable, !due.isEmpty else { return }
        for device in due {
            let content = UNMutableNotificationContent()
            content.title = String(localized: "\(device.name) pili azaldı")
            content.body = String(localized: "Pil %\(device.levels.lowest ?? 0) seviyesinde. Şarj etmeyi unutma.")
            content.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "MacPocket.bluetoothBattery.\(device.address)",
                                                                         content: content, trigger: nil))
        }
    }

    // MARK: Sources

    /// "BatteryPercent" of Apple's accessories (over Bluetooth, or USB while charging), keyed by normalized
    /// address.
    nonisolated static func registryLevels() -> [String: RegistryBattery] {
        var iterator = io_iterator_t()
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"), &iterator) == KERN_SUCCESS
        else { return [:] }
        defer { IOObjectRelease(iterator) }
        var levels: [String: RegistryBattery] = [:]
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            func property(_ key: String) -> Any? { IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
            guard let level = (property("BatteryPercent") as? NSNumber)?.intValue,
                  let address = property("DeviceAddress") as? String else { continue }
            levels[BluetoothBatteryParser.normalize(address)] = RegistryBattery(
                level: min(100, max(0, level)), productID: (property("ProductID") as? NSNumber)?.intValue ?? 0,
                wired: (property("Transport") as? String)?.lowercased() == "usb")
        }
        return levels
    }

    private static func systemProfiler() async -> Data? {
        let result = try? await BoundedProcess.run("/usr/sbin/system_profiler", ["-json", "-detailLevel", "basic", "SPBluetoothDataType"], timeout: 20)
        return result.flatMap { $0.status == 0 ? Data($0.output.utf8) : nil }
    }
}

extension Notification.Name {
    /// Asks the main window to open a tool by its catalog ID.
    static let pocketOpenTool = Notification.Name("MacPocket.openTool")
}

#if DEBUG
extension BluetoothBatteryService {
    var moduleDiagnosticResources: [String: Int] { ["timer": timer?.isValid == true ? 1 : 0] }

    /// Render tests: shows made-up accessories without reading this Mac.
    func showForRendering(_ devices: [BluetoothBatteryDevice], paired: [BluetoothPairedDevice] = [], logitechNeedsPermission: Bool,
                          updatedAt: Date?, turnedOff: Bool = false) {
        self.devices = devices
        self.paired = paired
        self.turnedOff = turnedOff
        // As if the profiler listed them; Logitech readings it never lists.
        profiled = devices.filter { !$0.address.hasPrefix("logitech:") }
        self.logitechNeedsPermission = logitechNeedsPermission
        self.updatedAt = updatedAt
    }
}
#endif
