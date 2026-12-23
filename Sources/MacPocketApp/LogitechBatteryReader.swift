import Foundation
import IOKit.hid
import MacPocketCore
import Synchronization

/// Reads the battery of Logitech Bluetooth mice and keyboards over HID++ 2.0. Opening a mouse or keyboard
/// needs Input Monitoring; without it `read()` reports `.notPermitted`. Runs on its own thread, given up on after
/// `deadline`.
enum LogitechBatteryReader {
    enum Outcome: Sendable {
        /// Every device found, with nil for one that did not answer in time.
        case readings([LogitechProbe])
        case notPermitted
        case none
        /// The read did not finish in time (a device stopped answering mid-write) or an earlier one is still stuck.
        case unavailable
    }

    /// Writing a report has no timeout of its own, so the whole read gets one; replies alone take at most a few
    /// seconds.
    static let deadline: TimeInterval = 8
    /// How long one request may stay unanswered.
    private static let replyTimeout: TimeInterval = 0.6
    /// True while a read thread runs, so a stuck one is not joined by another on every refresh.
    private static let reading = Mutex(false)

    static var accessGranted: Bool { IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted }

    /// Shows macOS's Input Monitoring prompt (or opens the settings once it was denied).
    static func requestAccess() { _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) }

    static func read() async -> Outcome {
        guard reading.withLock({ busy in
            guard !busy else { return false }
            busy = true
            return true
        }) else { return .unavailable }
        return await ThreadDeadline.run(seconds: deadline, name: "MacPocket Logitech battery") {
            defer { reading.withLock { $0 = false } }
            return readOnThisThread()
        } ?? .unavailable
    }

    private static func readOnThisThread() -> Outcome {
        // Only Bluetooth devices; receivers (Unifying/Bolt) address devices by slot instead. Two mice of the same model
        // are two devices.
        let nodes = LogitechHIDNode.connected().filter { $0.transport == .bluetooth }
        guard !nodes.isEmpty else { return .none }
        guard accessGranted else { return .notPermitted }
        return .readings(nodes.map { ($0.productName, $0.isKeyboard ? .keyboard : .mouse, battery(of: $0)) })
    }

    private static func battery(of node: LogitechHIDNode) -> HIDPPBattery.Reading? {
        guard let connection = node.open() else { return nil }
        defer { connection.close() }
        return HIDPPBattery.read(from: HIDPPDevice(link: connection, deviceIndex: HIDPP.directDevice,
                                                   softwareID: HIDPP.batterySoftwareID, timeout: replyTimeout))
    }
}
