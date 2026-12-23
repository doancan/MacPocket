import Foundation
import IOKit.hid
import MacPocketCore

/// An open connection to one HID device's HID++ collection. Reports arrive on the connection's own queue, so a
/// caller may wait for an answer on any other thread. Opening needs Input Monitoring. The device is shared, never
/// seized: the pointer keeps working and other programs keep their access.
final class HIDPPConnection: HIDPPLink, @unchecked Sendable {
    // Safe to share: `request`, `reply`, `closed` and `cancelled` are only touched under `condition`; the rest never changes.
    private let device: IOHIDDevice
    private let queue = DispatchQueue(label: "MacPocket.hidpp.reports", qos: .userInteractive)
    private let received: @Sendable (HIDPPMessage) -> Void
    private let condition = NSCondition()
    private var request: HIDPPMessage?
    private var reply: HIDPPReply?
    private var closed = false
    private var cancelled = false

    private static let bufferLength = 64

    /// Keeps the connection's report callback and buffer alive until macOS has delivered the last report.
    private final class Context {
        weak var connection: HIDPPConnection?
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: HIDPPConnection.bufferLength)
        deinit { buffer.deallocate() }
    }

    /// nil when macOS refuses to open the device. `received` gets every report that does not answer a request, on the
    /// connection's queue. The device must not be scheduled anywhere else.
    init?(device: IOHIDDevice, received: @escaping @Sendable (HIDPPMessage) -> Void = { _ in }) {
        guard IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else { return nil }
        self.device = device
        self.received = received
        let context = Context()
        context.connection = self
        let retained = Unmanaged.passRetained(context)
        IOHIDDeviceRegisterInputReportCallback(device, context.buffer, Self.bufferLength, { context, _, _, _, _, report, length in
            // An open keyboard delivers its key presses here too: anything but HID++ is dropped before it is copied.
            guard let context, length > 0, report[0] == HIDPP.shortReportID || report[0] == HIDPP.longReportID,
                  let message = HIDPPMessage(report: Array(UnsafeBufferPointer(start: report, count: length))) else { return }
            Unmanaged<Context>.fromOpaque(context).takeUnretainedValue().connection?.deliver(message)
        }, retained.toOpaque())
        IOHIDDeviceSetDispatchQueue(device, queue)
        // The device may be released only after this handler ran, so it holds both.
        IOHIDDeviceSetCancelHandler(device) {
            IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
            retained.release()
        }
        IOHIDDeviceActivate(device)
    }

    deinit { close() }

    /// Stops the reports and closes the device; a request in flight ends without an answer.
    func close() {
        condition.lock()
        let first = !closed
        closed = true
        condition.broadcast()
        condition.unlock()
        if first { IOHIDDeviceCancel(device) }
    }

    func cancelPending() {
        condition.lock()
        cancelled = request != nil
        condition.broadcast()
        condition.unlock()
    }

    /// One request at a time: callers use a connection from a single thread or serial queue.
    func exchange(_ request: HIDPPMessage, timeout: TimeInterval) -> HIDPPReply? {
        condition.lock()
        guard !closed else { condition.unlock(); return nil }
        self.request = request
        reply = nil
        cancelled = false
        condition.unlock()
        let report = request.report
        let sent = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(report[0]), report, report.count) == kIOReturnSuccess
        condition.lock()
        defer {
            self.request = nil
            condition.unlock()
        }
        guard sent else { return nil }
        let deadline = Date().addingTimeInterval(timeout)
        while reply == nil, !closed, !cancelled {
            guard condition.wait(until: deadline) else { break }
        }
        return reply
    }

    private func deliver(_ message: HIDPPMessage) {
        condition.lock()
        if reply == nil, let answer = request?.reply(in: message) {
            reply = answer
            condition.signal()
            condition.unlock()
            return
        }
        condition.unlock()
        received(message)
    }
}

/// A connected Logitech HID device with a HID++ collection.
struct LogitechHIDNode: Equatable, Sendable {
    /// I/O Registry entry ID; a device that reconnects gets a new one.
    let id: UInt64
    let productID: Int
    let productName: String
    let transport: LogitechTransport
    let isKeyboard: Bool

    static var matching: CFMutableDictionary? {
        guard let matching = IOServiceMatching(kIOHIDDeviceKey) else { return nil }
        (matching as NSMutableDictionary)[kIOHIDVendorIDKey] = HIDPP.vendorID
        return matching
    }

    /// nil for a Logitech device without a HID++ collection, such as a receiver's plain keyboard interface.
    init?(service: io_service_t) {
        var id: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS else { return nil }
        func property(_ key: String) -> Any? {
            IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        let pages = (property(kIOHIDDeviceUsagePairsKey) as? [[String: Any]] ?? [])
            .compactMap { ($0[kIOHIDDeviceUsagePageKey] as? NSNumber)?.intValue }
        guard let transport = LogitechTransport(transportName: property(kIOHIDTransportKey) as? String ?? "", usagePages: pages) else { return nil }
        self.transport = transport
        self.id = id
        productID = (property(kIOHIDProductIDKey) as? NSNumber)?.intValue ?? 0
        let name = (property(kIOHIDProductKey) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        productName = name.isEmpty ? "Logitech" : name
        isKeyboard = (property(kIOHIDPrimaryUsageKey) as? NSNumber)?.intValue == Int(kHIDUsage_GD_Keyboard)
    }

    init(id: UInt64, productID: Int, productName: String, transport: LogitechTransport, isKeyboard: Bool = false) {
        self.id = id
        self.productID = productID
        self.productName = productName
        self.transport = transport
        self.isKeyboard = isKeyboard
    }

    /// The Logitech devices connected now, in a stable order.
    static func connected() -> [LogitechHIDNode] {
        var iterator: io_iterator_t = 0
        guard let matching, IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        return services(in: iterator).sorted { $0.id < $1.id }
    }

    /// Empties `iterator`, which also arms a matching notification for the next change.
    static func services(in iterator: io_iterator_t) -> [LogitechHIDNode] {
        var nodes: [LogitechHIDNode] = []
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { return nodes }
            if let node = LogitechHIDNode(service: service) { nodes.append(node) }
            IOObjectRelease(service)
        }
    }

    func open(received: @escaping @Sendable (HIDPPMessage) -> Void = { _ in }) -> HIDPPConnection? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(id))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        return IOHIDDeviceCreate(kCFAllocatorDefault, service).flatMap { HIDPPConnection(device: $0, received: received) }
    }
}
