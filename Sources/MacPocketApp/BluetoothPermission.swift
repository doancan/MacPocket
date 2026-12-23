import AppKit
import CoreBluetooth

/// MacPocket's Bluetooth permission: read without asking, asked for only when the person clicks.
@MainActor final class BluetoothPermission: NSObject, ObservableObject, CBCentralManagerDelegate {
    static let shared = BluetoothPermission()
    static let settingsURL = "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"

    @Published private(set) var allowed = CBManager.authorization == .allowedAlways
    /// Kept only while macOS's prompt is open: creating it is what shows the prompt.
    private var prompt: CBCentralManager?
    private var grantHandlers: [@MainActor () -> Void] = []
    /// How many times the permission was granted while MacPocket runs; readers holding a client made before a grant
    /// compare it to make a new one.
    private(set) var grants = 0

    func refresh() {
        let now = CBManager.authorization == .allowedAlways
        guard now != allowed else { return }
        allowed = now
        guard now else { return }
        grants += 1
        for handler in grantHandlers { handler() }
    }

    /// Runs `handler` each time the permission turns on while MacPocket runs.
    func onGrant(_ handler: @escaping @MainActor () -> Void) { grantHandlers.append(handler) }

    /// Shows macOS's prompt the first time; once answered, macOS no longer asks, so System Settings opens instead.
    func request() {
        guard CBManager.authorization == .notDetermined else {
            if let url = URL(string: Self.settingsURL) { NSWorkspace.shared.open(url) }
            return
        }
        prompt = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    /// Called on the main queue (the manager's queue) once the person answered.
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            guard CBManager.authorization != .notDetermined else { return }
            prompt = nil
            refresh()
        }
    }
}
