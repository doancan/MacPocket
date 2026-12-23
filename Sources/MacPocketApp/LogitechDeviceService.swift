import AppKit
import Combine
import MacPocketCore

/// The connected Logitech devices for the Fare page and the button assignments. Devices are opened only while the page
/// shows them or an assignment needs them, and get every button back when that ends.
@MainActor final class LogitechDeviceService: ObservableObject {
    /// Logitech's own background software, which diverts the same buttons. G HUB, Options and Options+ agents.
    nonisolated private static let vendorSoftware = ["com.logi.optionsplus", "com.logi.cp-dev-mgr", "com.logi.ghub", "com.logitech.manager"]
    /// Quitting waits this long for the devices; a silent one forgets the diverts when it disconnects.
    private static let quitDeadline: TimeInterval = 1

    @Published private(set) var state = LogitechDeviceEngine.State()
    /// The running Logitech program that may act on the same buttons.
    @Published private(set) var vendorSoftwareName: String?
    private(set) var isActive = false
    private var request: LogitechDivertRequest?
    private var engine: LogitechDeviceEngine?

    /// Without `hardware` the service stays empty: for tests and renders. `event` is called on the engine's queue.
    init(hardware: (any LogitechHardware)?, event: @escaping @Sendable (LogitechDeviceEngine.Event) -> Void) {
        guard let hardware else { return }
        engine = LogitechDeviceEngine(hardware: hardware, vendorSoftwareRuns: { Self.runningVendorSoftware() != nil }, publish: { [weak self] state in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.show(state) } }
        }, event: event)
    }

    /// The buttons of the connected mice that only HID++ reports.
    var inputs: [MouseButtonInput] {
        let controls = Set(state.devices.flatMap { device in
            device.profile.assignableControls.map(\.cid).filter { !device.heldByOthers.controls.contains($0) }
        })
        return controls.sorted().compactMap(MouseButtonInput.init(logitechControl:))
    }

    func update(active: Bool, request: LogitechDivertRequest) {
        guard let engine else { return }
        if active != isActive {
            isActive = active
            self.request = nil
            if active { engine.start() } else { engine.stop() }
        }
        guard active, request != self.request else { return }
        self.request = request
        engine.setRequest(request)
    }

    func waitUntilStopped() { engine?.stop(wait: Self.quitDeadline) }

    func refreshAccess() {
        guard isActive else { return }
        engine?.refreshAccess()
        refreshVendorSoftware()
    }

    /// Shows macOS's prompt; once it was answered, macOS no longer asks and the card's settings button is the way.
    func requestAccess() { LogitechBatteryReader.requestAccess() }

    private func show(_ state: LogitechDeviceEngine.State) {
        self.state = state
        refreshVendorSoftware()
    }

    private func refreshVendorSoftware() {
        let name = Self.runningVendorSoftware()
        if vendorSoftwareName != name { vendorSoftwareName = name }
    }

    nonisolated private static func runningVendorSoftware() -> String? {
        let running = NSWorkspace.shared.runningApplications.first { application in
            vendorSoftware.contains { application.bundleIdentifier?.hasPrefix($0) == true }
        }
        return running.map { $0.localizedName ?? "Logitech" }
    }

    #if DEBUG
    func showForRendering(_ state: LogitechDeviceEngine.State, vendorSoftwareName: String? = nil) {
        self.state = state
        self.vendorSoftwareName = vendorSoftwareName
    }
    #endif
}
