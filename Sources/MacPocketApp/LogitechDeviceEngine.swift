import Foundation
import IOKit
import IOKit.hid
import MacPocketCore

/// An open device as the engine uses it; tests stand in for the hardware here.
protocol LogitechLink: HIDPPLink, Sendable {
    func close()
}

extension HIDPPConnection: LogitechLink {}

/// Finds and opens Logitech devices.
protocol LogitechHardware: Sendable {
    /// Whether macOS lets MacPocket open them (Input Monitoring).
    var accessGranted: Bool { get }
    /// Reports the devices connected now and later, on `queue`, until `stop`.
    func start(queue: DispatchQueue, arrived: @escaping @Sendable (LogitechHIDNode) -> Void, left: @escaping @Sendable (UInt64) -> Void)
    /// Called on the queue given to `start`.
    func stop()
    func open(_ node: LogitechHIDNode, received: @escaping @Sendable (HIDPPMessage) -> Void) -> (any LogitechLink)?
}

/// The devices as the I/O Registry reports them.
final class SystemLogitechHardware: LogitechHardware, @unchecked Sendable {
    // Safe to share: `port`, `iterators` and the closures are only touched on the queue given to `start`.
    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private var arrived: (@Sendable (LogitechHIDNode) -> Void)?
    private var left: (@Sendable (UInt64) -> Void)?

    var accessGranted: Bool { LogitechBatteryReader.accessGranted }

    func start(queue: DispatchQueue, arrived: @escaping @Sendable (LogitechHIDNode) -> Void, left: @escaping @Sendable (UInt64) -> Void) {
        queue.async { [self] in
            stop()
            guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
            self.port = port
            self.arrived = arrived
            self.left = left
            IONotificationPortSetDispatchQueue(port, queue)
            // `stop` destroys the port on this queue, so no callback outlives it; the engine keeps this object alive.
            let context = Unmanaged.passUnretained(self).toOpaque()
            observe(kIOFirstMatchNotification, port: port, context: context) { context, iterator in
                guard let context else { return }
                Unmanaged<SystemLogitechHardware>.fromOpaque(context).takeUnretainedValue().connected(iterator)
            }
            observe(kIOTerminatedNotification, port: port, context: context) { context, iterator in
                guard let context else { return }
                Unmanaged<SystemLogitechHardware>.fromOpaque(context).takeUnretainedValue().disconnected(iterator)
            }
        }
    }

    private func observe(_ notification: String, port: IONotificationPortRef, context: UnsafeMutableRawPointer,
                         _ callback: @escaping IOServiceMatchingCallback) {
        var iterator: io_iterator_t = 0
        guard let matching = LogitechHIDNode.matching,
              IOServiceAddMatchingNotification(port, notification, matching, callback, context, &iterator) == KERN_SUCCESS else { return }
        iterators.append(iterator)
        // Emptying the iterator arms the notification; the first one also lists what is connected already.
        callback(context, iterator)
    }

    private func connected(_ iterator: io_iterator_t) {
        for node in LogitechHIDNode.services(in: iterator) { arrived?(node) }
    }

    private func disconnected(_ iterator: io_iterator_t) {
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { return }
            var id: UInt64 = 0
            if IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS { left?(id) }
            IOObjectRelease(service)
        }
    }

    func stop() {
        for iterator in iterators { IOObjectRelease(iterator) }
        iterators = []
        if let port { IONotificationPortDestroy(port) }
        port = nil
        arrived = nil
        left = nil
    }

    func open(_ node: LogitechHIDNode, received: @escaping @Sendable (HIDPPMessage) -> Void) -> (any LogitechLink)? {
        node.open(received: received)
    }
}

/// One device MacPocket read.
struct LogitechDeviceState: Identifiable, Equatable, Sendable {
    let id: String
    let profile: LogitechDeviceProfile
    /// Controls another program holds; MacPocket leaves them alone.
    let heldByOthers: LogitechDiverts
}

/// A connected device or receiver MacPocket could not read anything from.
struct LogitechUnreadDevice: Identifiable, Equatable, Sendable {
    let hid: LogitechHIDNode
    /// For the device information, in English like the rest of it.
    let reason: String
    var id: UInt64 { hid.id }
}

/// Reads the connected Logitech devices and diverts the controls that have an action, on one serial queue: a slow or
/// silent device never blocks the main thread. A divert is temporary; the device also forgets it when it disconnects.
final class LogitechDeviceEngine: @unchecked Sendable {
    // Safe to share: every stored variable is only touched on `queue`.

    struct State: Equatable, Sendable {
        var devices: [LogitechDeviceState] = []
        var unread: [LogitechUnreadDevice] = []
        /// A Logitech device is connected, but macOS does not let MacPocket open it.
        var needsAccess = false
    }

    /// What the person did with a diverted control.
    enum Event: Equatable, Sendable {
        case pressed(UInt16)
        case thumbWheel(left: Bool)
    }

    /// The device needs a moment after it reconnects before it accepts requests.
    static let reconnectDelay: TimeInterval = 0.2
    /// A device that did not answer is asked again a few times: right after it connects or wakes it may stay silent.
    static let retryDelay: TimeInterval = 1
    static let maximumRetries = 3
    private static let replyTimeout: TimeInterval = 0.6

    private final class Device {
        let nodeID: UInt64
        let endpoint: HIDPPDevice
        let state: LogitechDeviceState
        /// What MacPocket diverted on the device.
        var diverted = LogitechDiverts()
        var presses = LogitechPressTracker()
        var wheel = LogitechThumbWheelTracker()
        var retries = 0
        /// The device may have forgotten what it was told, so all of it is sent again.
        var outdated = false

        init(nodeID: UInt64, endpoint: HIDPPDevice, state: LogitechDeviceState) {
            self.nodeID = nodeID
            self.endpoint = endpoint
            self.state = state
        }
    }

    private final class Node {
        let hid: LogitechHIDNode
        var link: (any LogitechLink)?
        var devices: [UInt8: Device] = [:]
        /// Receiver slots waiting to be read.
        var pendingSlots: Set<UInt8> = []
        /// Why nothing was read, once there is nothing left to try.
        var failure: String?
        init(_ hid: LogitechHIDNode) { self.hid = hid }
    }

    private let queue: DispatchQueue
    private let hardware: any LogitechHardware
    /// Whether Logitech's own software runs, so a control found diverted belongs to it rather than to an earlier
    /// MacPocket that did not quit cleanly.
    private let vendorSoftwareRuns: @Sendable () -> Bool
    private let after: @Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void
    private let publish: @Sendable (State) -> Void
    private let event: @Sendable (Event) -> Void
    private var nodes: [UInt64: Node] = [:]
    private var request = LogitechDivertRequest.only(.init())
    private var published = State()
    private var running = false

    /// `publish` and `event` are called on `queue`. `after` runs work on `queue` later; tests run it at will.
    init(hardware: any LogitechHardware, vendorSoftwareRuns: @escaping @Sendable () -> Bool,
         queue: DispatchQueue = DispatchQueue(label: "MacPocket.logitech", qos: .userInitiated),
         after: (@Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void)? = nil,
         publish: @escaping @Sendable (State) -> Void, event: @escaping @Sendable (Event) -> Void) {
        self.hardware = hardware
        self.vendorSoftwareRuns = vendorSoftwareRuns
        self.queue = queue
        self.after = after ?? { delay, work in queue.asyncAfter(deadline: .now() + delay, execute: work) }
        self.publish = publish
        self.event = event
    }

    func start() {
        queue.async { [self] in
            guard !running else { return }
            running = true
            hardware.start(queue: queue, arrived: { [weak self] in self?.arrived($0) }, left: { [weak self] in self?.left($0) })
        }
    }

    /// Gives every control back and closes the devices. With `wait`, returns once that is done or after `wait` seconds:
    /// a device that stopped answering must not hold up quitting.
    func stop(wait: TimeInterval? = nil) {
        let done = DispatchSemaphore(value: 0)
        queue.async { [self] in
            defer { done.signal() }
            guard running else { return }
            running = false
            hardware.stop()
            request = .only(.init())
            for node in nodes.values {
                for device in node.devices.values { apply(to: device) }
                node.link?.close()
            }
            nodes = [:]
            refreshState()
        }
        if let wait { _ = done.wait(timeout: .now() + wait) }
    }

    func setRequest(_ wanted: LogitechDivertRequest) {
        queue.async { [self] in
            guard running, wanted != request else { return }
            request = wanted
            for device in devices { apply(to: device) }
        }
    }

    /// Opens the devices that could not be opened, in case Input Monitoring was allowed meanwhile.
    func refreshAccess() {
        queue.async { [self] in
            guard running else { return }
            for node in nodes.values where node.link == nil { connect(node) }
            refreshState()
        }
    }

    private var devices: [Device] { nodes.values.flatMap(\.devices.values) }

    // MARK: Devices

    private func arrived(_ hid: LogitechHIDNode) {
        guard running, nodes[hid.id] == nil else { return }
        let node = Node(hid)
        nodes[hid.id] = node
        connect(node)
        refreshState()
    }

    private func left(_ id: UInt64) {
        guard let node = nodes.removeValue(forKey: id) else { return }
        node.link?.close()
        refreshState()
    }

    private func connect(_ node: Node) {
        let id = node.hid.id
        guard hardware.accessGranted else { return }
        node.failure = nil
        guard let link = hardware.open(node.hid, received: { [weak self] message in
            guard let self else { return }
            queue.async { self.received(message, from: id) }
        }) else {
            node.failure = "macOS did not open the device"
            return
        }
        node.link = link
        read(node, retry: 0)
    }

    /// Reads the device itself, or, when it is a receiver, the devices paired with it.
    private func read(_ node: Node, retry: Int) {
        guard let link = node.link else { return }
        do throws(HIDPPFailure) {
            try readDevice(at: HIDPP.directDevice, of: node, over: link)
        } catch {
            switch error {
            case .refused(.v1) where node.hid.transport == .usb:
                // A receiver: it speaks HID++ 1.0 itself. An empty or sleeping slot refuses at once.
                for slot in HIDPP.receiverSlots { try? readDevice(at: slot, of: node, over: link) }
                if node.devices.isEmpty { node.failure = "a receiver without a paired device that answers" }
            case .noAnswer where retry < Self.maximumRetries:
                later(Self.retryDelay, node.hid.id) { engine, node in
                    guard node.devices.isEmpty else { return }
                    engine.read(node, retry: retry + 1)
                    engine.refreshState()
                }
            case .noAnswer: node.failure = "no answer to HID++ requests"
            case .refused(let error): node.failure = error.description
            case .malformed: node.failure = "not a HID++ 2.0 device, or an answer that does not follow it"
            }
        }
    }

    private func readDevice(at index: UInt8, of node: Node, over link: any LogitechLink) throws(HIDPPFailure) {
        let endpoint = HIDPPDevice(link: link, deviceIndex: index, softwareID: HIDPP.controlsSoftwareID, timeout: Self.replyTimeout)
        let profile = try LogitechDeviceProfile.read(endpoint, productName: node.hid.productName, productID: node.hid.productID,
                                                     transport: node.hid.transport)
        let state = LogitechDeviceState(id: "\(node.hid.id)-\(index)", profile: profile,
                                        heldByOthers: vendorSoftwareRuns() ? profile.foundDiverted : .init())
        let device = Device(nodeID: node.hid.id, endpoint: endpoint, state: state)
        // Left behind by a MacPocket that did not quit cleanly: ours to use or to give back.
        if state.heldByOthers == .init() { device.diverted = profile.foundDiverted }
        node.devices[index] = device
        apply(to: device)
    }

    private func refreshState() {
        let unread = nodes.values.filter(\.devices.isEmpty).compactMap { node in
            node.failure.map { LogitechUnreadDevice(hid: node.hid, reason: $0) }
        }
        let state = State(devices: devices.map(\.state).sorted { ($0.profile.name, $0.id) < ($1.profile.name, $1.id) },
                          unread: unread.sorted { $0.id < $1.id },
                          needsAccess: !nodes.isEmpty && !hardware.accessGranted)
        guard state != published else { return }
        published = state
        publish(state)
    }

    // MARK: Diverting

    /// Brings the device to what is wanted now. A device that stays silent is asked again later.
    private func apply(to device: Device) {
        let profile = device.state.profile
        let wanted = request.diverts(for: profile, heldByOthers: device.state.heldByOthers)
        let afresh = device.outdated
        guard afresh || wanted != device.diverted else { return }
        var silent = false
        if let index = profile.reprogIndex {
            let changed = afresh ? wanted.controls.union(device.diverted.controls) : wanted.controls.symmetricDifference(device.diverted.controls)
            for cid in changed.sorted() {
                let divert = wanted.controls.contains(cid)
                do throws(HIDPPFailure) {
                    try device.endpoint.setDiverted(divert, cid: cid, reprogIndex: index)
                    if divert { device.diverted.controls.insert(cid) } else {
                        device.diverted.controls.remove(cid)
                        device.presses.forget(cid)
                    }
                } catch {
                    if error == .noAnswer { silent = true; break }
                }
            }
        }
        if !silent, wanted.thumbWheel != device.diverted.thumbWheel || (afresh && wanted.thumbWheel), let index = profile.thumbWheelIndex {
            do throws(HIDPPFailure) {
                try device.endpoint.setThumbWheelDiverted(wanted.thumbWheel, index: index)
                device.diverted.thumbWheel = wanted.thumbWheel
            } catch {
                silent = error == .noAnswer
            }
        }
        guard silent else {
            device.retries = 0
            device.outdated = false
            return
        }
        guard running, device.retries < Self.maximumRetries else { return }
        device.retries += 1
        let index = device.endpoint.deviceIndex
        later(Self.retryDelay, device.nodeID) { engine, node in
            if let device = node.devices[index] { engine.apply(to: device) }
        }
    }

    /// Runs `work` later if the node is still connected.
    private func later(_ delay: TimeInterval, _ id: UInt64, _ work: @escaping @Sendable (LogitechDeviceEngine, Node) -> Void) {
        after(delay) { [weak self] in
            guard let self, running, let node = nodes[id] else { return }
            work(self, node)
        }
    }

    // MARK: Events

    private func received(_ message: HIDPPMessage, from id: UInt64) {
        guard running, let node = nodes[id] else { return }
        guard let device = node.devices[message.deviceIndex] else {
            appeared(at: message.deviceIndex, of: node)
            return
        }
        switch LogitechDeviceEvent.parse(message, profile: device.state.profile) {
        case .divertedButtons(let held):
            for cid in device.presses.update(held).pressed where device.diverted.controls.contains(cid) { event(.pressed(cid)) }
        case .thumbWheel(let rotation, let ended):
            guard device.diverted.thumbWheel, let wheel = device.state.profile.thumbWheel,
                  let left = device.wheel.turned(rotation: rotation, ended: ended, wheel: wheel) else { return }
            event(.thumbWheel(left: left))
        case .reconnected:
            later(Self.reconnectDelay, id) { engine, node in
                guard let device = node.devices[message.deviceIndex] else { return }
                device.outdated = true
                device.retries = 0
                engine.apply(to: device)
            }
        case nil: break
        }
    }

    /// A paired device that was off or asleep when the receiver was read said something.
    private func appeared(at index: UInt8, of node: Node) {
        guard HIDPP.receiverSlots.contains(index), node.hid.transport == .usb, node.pendingSlots.insert(index).inserted else { return }
        later(Self.reconnectDelay, node.hid.id) { engine, node in
            node.pendingSlots.remove(index)
            guard node.devices[index] == nil, let link = node.link else { return }
            try? engine.readDevice(at: index, of: node, over: link)
            engine.refreshState()
        }
    }
}
