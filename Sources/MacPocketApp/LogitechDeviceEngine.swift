import Foundation
import IOKit
import IOKit.hid
import MacPocketCore

/// An open device as the engine uses it; tests stand in for the hardware here.
protocol LogitechLink: HIDPPLink, Sendable {
    func close()
    /// As `exchange`, but asks nothing when `stopped` says so.
    func exchange(_ request: HIDPPMessage, timeout: TimeInterval, unless stopped: () -> Bool) -> HIDPPReply?
    /// Ends the exchange in flight, if any, without an answer. Called from another thread than the exchange.
    func cancelPending()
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
    var heldByOthers: LogitechDiverts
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
    // Safe to share: every stored variable is only touched on `queue`; `interruption` guards itself.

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
    /// A device that did not answer is asked again: right after it connects or wakes it may stay silent.
    static let retryDelay: TimeInterval = 1
    static let maximumRetries = 2
    /// How often a device that shows itself is read without success before MacPocket stops trying.
    static let maximumAttempts = 5
    /// How long the first answer may take. A sleeping mouse wakes on the question; Solaar and the Linux driver wait
    /// 4 and 5 seconds.
    private static let wakeTimeout: TimeInterval = 4
    private static let replyTimeout: TimeInterval = 2
    /// A receiver answers for itself at once.
    private static let receiverTimeout: TimeInterval = 1
    /// While everything is given back, no device may hold up the others.
    private static let releaseTimeout: TimeInterval = 0.25

    private final class Device {
        /// Asks nothing once MacPocket is stopping.
        let endpoint: HIDPPDevice
        /// For giving everything back then.
        let releasing: HIDPPDevice
        /// The device in MacPocket's record of its own diverts.
        let key: String
        var state: LogitechDeviceState
        /// What MacPocket diverted on the device.
        var diverted = LogitechDiverts()
        var presses = LogitechPressTracker()
        var wheel = LogitechThumbWheelTracker()
        var retries = 0
        /// The device may have forgotten what it was told, so all of it is sent again.
        var outdated = false

        init(endpoint: HIDPPDevice, releasing: HIDPPDevice, key: String, state: LogitechDeviceState) {
            self.endpoint = endpoint
            self.releasing = releasing
            self.key = key
            self.state = state
        }
    }

    private final class Node {
        let hid: LogitechHIDNode
        var link: (any LogitechLink)?
        /// Closed for good after it was read: there is nothing on it to listen to.
        var finished = false
        var isReceiver = false
        var devices: [UInt8: Device] = [:]
        /// Device indexes waiting to be read, and how often each was read without success.
        var pending: Set<UInt8> = []
        var attempts: [UInt8: Int] = [:]
        /// Why nothing was read, once there is nothing left to try.
        var failure: String?
        init(_ hid: LogitechHIDNode) { self.hid = hid }
    }

    /// Lets `stop`, called from another thread, end a read in progress: the buttons of the other devices must be given
    /// back before MacPocket quits.
    private final class Interruption: @unchecked Sendable {
        // Safe to share: both variables are only touched under `lock`.
        private let lock = NSLock()
        private var stops = 0
        private var links: [UInt64: any LogitechLink] = [:]

        var isStopping: Bool { lock.withLock { stops > 0 } }
        func opened(_ link: any LogitechLink, for id: UInt64) { lock.withLock { links[id] = link } }
        func closed(_ id: UInt64) { lock.withLock { links[id] = nil } }
        func begin() {
            let open = lock.withLock { stops += 1; return Array(links.values) }
            for link in open { link.cancelPending() }
        }
        func end() { lock.withLock { stops -= 1 } }
    }

    /// A link that asks nothing more once MacPocket is stopping. Only giving the buttons back uses the link itself.
    private final class ReadingLink: HIDPPLink {
        private let link: any LogitechLink
        private let interruption: Interruption
        init(_ link: any LogitechLink, _ interruption: Interruption) { self.link = link; self.interruption = interruption }
        func exchange(_ request: HIDPPMessage, timeout: TimeInterval) -> HIDPPReply? {
            link.exchange(request, timeout: timeout, unless: { interruption.isStopping })
        }
    }

    private let queue: DispatchQueue
    private let hardware: any LogitechHardware
    private let ledger: LogitechDivertLedger
    private let after: @Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void
    private let publish: @Sendable (State) -> Void
    private let event: @Sendable (Event) -> Void
    private let interruption = Interruption()
    private var nodes: [UInt64: Node] = [:]
    private var request = LogitechDivertRequest.only(.init())
    private var published = State()
    private var running = false

    /// `publish` and `event` are called on `queue`. `after` runs work on `queue` later; tests run it at will.
    init(hardware: any LogitechHardware, ledger: LogitechDivertLedger,
         queue: DispatchQueue = DispatchQueue(label: "MacPocket.logitech", qos: .userInitiated),
         after: (@Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void)? = nil,
         publish: @escaping @Sendable (State) -> Void, event: @escaping @Sendable (Event) -> Void) {
        self.hardware = hardware
        self.ledger = ledger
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

    /// Gives every control back and closes the devices, ending a read in progress. With `wait`, returns once that is
    /// done or after `wait` seconds: a device that stopped answering must not hold up quitting.
    func stop(wait: TimeInterval? = nil) {
        interruption.begin()
        let done = DispatchSemaphore(value: 0)
        queue.async { [self] in
            defer {
                interruption.end()
                done.signal()
            }
            guard running else { return }
            running = false
            hardware.stop()
            request = .only(.init())
            for device in devices { release(device) }
            for node in nodes.values { close(node) }
            nodes = [:]
            refreshState()
        }
        if let wait { _ = done.wait(timeout: .now() + wait) }
    }

    func setRequest(_ wanted: LogitechDivertRequest) {
        queue.async { [self] in
            guard running, wanted != request else { return }
            request = wanted
            for node in nodes.values { for device in node.devices.values { apply(to: device, of: node.hid.id) } }
        }
    }

    /// Looks again at what may have changed outside MacPocket: Input Monitoring, and the controls another program held.
    func refresh() {
        queue.async { [self] in
            guard running else { return }
            for node in nodes.values {
                node.attempts = [:]
                if node.link == nil, !node.finished { connect(node) }
                for device in node.devices.values where device.state.heldByOthers != .init() {
                    recheckHeld(device)
                    apply(to: device, of: node.hid.id)
                }
            }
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
        close(node)
        // The device forgot its diverts with the connection.
        for device in node.devices.values { ledger.set(.init(), for: device.key) }
        refreshState()
    }

    private func close(_ node: Node) {
        interruption.closed(node.hid.id)
        node.link?.close()
        node.link = nil
    }

    private func connect(_ node: Node) {
        let id = node.hid.id
        guard hardware.accessGranted, !interruption.isStopping else { return }
        node.failure = nil
        guard let link = hardware.open(node.hid, received: { [weak self] message in
            guard let self else { return }
            queue.async { self.received(message, from: id) }
        }) else {
            node.failure = "macOS did not open the device"
            return
        }
        node.link = link
        interruption.opened(link, for: id)
        read(node, retry: 0)
    }

    /// Reads the device itself, or, when it is a receiver, the devices paired with it.
    private func read(_ node: Node, retry: Int) {
        guard let link = node.link else { return }
        if node.hid.transport == .usb, answersAsReceiver(link) {
            readSlots(of: node, over: link)
            return
        }
        do throws(HIDPPFailure) {
            try readDevice(at: HIDPP.directDevice, of: node, over: link)
            closeIfFinished(node)
        } catch {
            switch error {
            // A receiver too slow for the short question: its refusal answers this one.
            case .refused(.v1) where node.hid.transport == .usb:
                readSlots(of: node, over: link)
                return
            case .noAnswer where retry < Self.maximumRetries:
                later(Self.retryDelay, node.hid.id) { engine, node in
                    guard node.devices.isEmpty else { return }
                    engine.read(node, retry: retry + 1)
                    engine.refreshState()
                }
                return
            // Stays open: a mouse that slept through the questions is read once it says something.
            case .noAnswer: node.failure = "no answer to HID++ requests"
            case .refused(let error): node.failure = error.description
            case .malformed: node.failure = "not a HID++ 2.0 device, or an answer that does not follow it"
            }
            if error != .noAnswer || node.hid.isKeyboard { finish(node) }
        }
    }

    private func readSlots(of node: Node, over link: any LogitechLink) {
        node.isReceiver = true
        // An empty or sleeping slot refuses at once.
        for slot in HIDPP.receiverSlots { try? readDevice(at: slot, of: node, over: link) }
        if node.devices.isEmpty { node.failure = "a receiver without a paired device that answers" }
    }

    /// A receiver speaks HID++ 1.0 itself and refuses the question; it is sure to understand only a short report.
    private func answersAsReceiver(_ link: any LogitechLink) -> Bool {
        let endpoint = HIDPPDevice(link: ReadingLink(link, interruption), deviceIndex: HIDPP.directDevice, softwareID: HIDPP.controlsSoftwareID)
        do throws(HIDPPFailure) {
            _ = try endpoint.protocolVersion(short: true, timeout: Self.receiverTimeout)
            return false
        } catch {
            if case .refused(.v1) = error { return true }
            return false
        }
    }

    /// Closes a device MacPocket has nothing to listen to on. A Bluetooth keyboard delivers every key press to whoever
    /// has it open, so it stays open only while it is read.
    private func closeIfFinished(_ node: Node) {
        guard !node.isReceiver, let device = node.devices[HIDPP.directDevice], !device.state.profile.hasAssignableInput else { return }
        finish(node)
    }

    private func finish(_ node: Node) {
        node.finished = true
        close(node)
    }

    private func readDevice(at index: UInt8, of node: Node, over link: any LogitechLink) throws(HIDPPFailure) {
        func endpoint(_ link: any HIDPPLink, timeout: TimeInterval) -> HIDPPDevice {
            HIDPPDevice(link: link, deviceIndex: index, softwareID: HIDPP.controlsSoftwareID, timeout: timeout)
        }
        let asking = endpoint(ReadingLink(link, interruption), timeout: Self.replyTimeout)
        let profile = try LogitechDeviceProfile.read(asking, productName: node.hid.productName,
                                                     productID: node.hid.productID, transport: node.hid.transport,
                                                     wakeTimeout: node.isReceiver ? Self.replyTimeout : Self.wakeTimeout)
        let id = "\(node.hid.id)-\(index)"
        // The name tells a mouse from another one paired in the same slot.
        let device = Device(endpoint: asking, releasing: endpoint(link, timeout: Self.releaseTimeout), key: id + "-" + profile.name,
                            state: LogitechDeviceState(id: id, profile: profile, heldByOthers: .init()))
        sortOut(profile.foundDiverted, on: device)
        node.devices[index] = device
        node.attempts[index] = nil
        apply(to: device, of: node.hid.id)
    }

    /// Of what is diverted on the device, MacPocket's own is what its record says; the rest belongs to other programs.
    private func sortOut(_ found: LogitechDiverts, on device: Device) {
        let recorded = ledger.diverts(for: device.key)
        device.diverted = LogitechDiverts(controls: found.controls.intersection(recorded.controls), thumbWheel: found.thumbWheel && recorded.thumbWheel)
        device.state.heldByOthers = LogitechDiverts(controls: found.controls.subtracting(recorded.controls),
                                                    thumbWheel: found.thumbWheel && !recorded.thumbWheel)
        ledger.set(device.diverted, for: device.key)
    }

    /// Asks again about the controls another program held; those it gave back are free. No answer changes nothing, and
    /// a device that leaves one question open is not asked the next.
    private func recheckHeld(_ device: Device) {
        let profile = device.state.profile
        if let index = profile.reprogIndex {
            for cid in device.state.heldByOthers.controls.sorted() {
                do throws(HIDPPFailure) {
                    if try !device.endpoint.isDiverted(cid, reprogIndex: index) { device.state.heldByOthers.controls.remove(cid) }
                } catch {
                    if error == .noAnswer { return }
                }
            }
        }
        if device.state.heldByOthers.thumbWheel, let index = profile.thumbWheelIndex,
           (try? device.endpoint.isThumbWheelDiverted(index: index)) == false {
            device.state.heldByOthers.thumbWheel = false
        }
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
    private func apply(to device: Device, of node: UInt64) {
        let wanted = request.diverts(for: device.state.profile, heldByOthers: device.state.heldByOthers)
        // Stopping gives everything back; a divert written down now would only be one more question then.
        guard !interruption.isStopping, device.outdated || wanted != device.diverted else { return }
        // Written first: killed in between, MacPocket still knows the divert is its own.
        ledger.set(LogitechDiverts(controls: device.diverted.controls.union(wanted.controls),
                                   thumbWheel: device.diverted.thumbWheel || wanted.thumbWheel), for: device.key)
        let answered = send(wanted, to: device, over: device.endpoint, stopsWhenSilent: true)
        ledger.set(LogitechDiverts(controls: device.diverted.controls.union(answered ? [] : wanted.controls),
                                   thumbWheel: device.diverted.thumbWheel || (!answered && wanted.thumbWheel)), for: device.key)
        guard !answered else {
            device.retries = 0
            device.outdated = false
            return
        }
        guard device.retries < Self.maximumRetries else { return }
        device.retries += 1
        let index = device.endpoint.deviceIndex
        later(Self.retryDelay, node) { engine, node in
            if let device = node.devices[index] { engine.apply(to: device, of: node.hid.id) }
        }
    }

    /// Gives back everything MacPocket diverted on the device, without waiting long for any answer.
    private func release(_ device: Device) {
        // Also what was asked for without an answer: the device may have taken it.
        device.diverted.controls.formUnion(ledger.diverts(for: device.key).controls)
        device.diverted.thumbWheel = device.diverted.thumbWheel || ledger.diverts(for: device.key).thumbWheel
        guard device.diverted != .init() else { return }
        send(.init(), to: device, over: device.releasing, stopsWhenSilent: false)
        ledger.set(device.diverted, for: device.key)
    }

    /// Sends the difference between what the device has and `wanted`, or all of it when the device may have forgotten.
    /// False when the device left a request unanswered.
    @discardableResult
    private func send(_ wanted: LogitechDiverts, to device: Device, over endpoint: HIDPPDevice, stopsWhenSilent: Bool) -> Bool {
        let profile = device.state.profile, afresh = device.outdated
        var answered = true
        if let index = profile.reprogIndex {
            let changed = afresh ? wanted.controls.union(device.diverted.controls) : wanted.controls.symmetricDifference(device.diverted.controls)
            for cid in changed.sorted() {
                let divert = wanted.controls.contains(cid)
                do throws(HIDPPFailure) {
                    try endpoint.setDiverted(divert, cid: cid, reprogIndex: index)
                    if divert { device.diverted.controls.insert(cid) } else {
                        device.diverted.controls.remove(cid)
                        device.presses.forget(cid)
                    }
                } catch {
                    guard error == .noAnswer else { continue }
                    answered = false
                    if stopsWhenSilent { return false }
                }
            }
        }
        if wanted.thumbWheel != device.diverted.thumbWheel || (afresh && wanted.thumbWheel), let index = profile.thumbWheelIndex {
            do throws(HIDPPFailure) {
                try endpoint.setThumbWheelDiverted(wanted.thumbWheel, index: index)
                device.diverted.thumbWheel = wanted.thumbWheel
            } catch {
                if error == .noAnswer { answered = false }
            }
        }
        return answered
    }

    /// Runs `work` later if the node is still connected.
    private func later(_ delay: TimeInterval, _ id: UInt64, _ work: @escaping @Sendable (LogitechDeviceEngine, Node) -> Void) {
        after(delay) { [weak self] in
            guard let self, running, let node = nodes[id] else { return }
            work(self, node)
        }
    }

    // MARK: Events

    private func received(_ report: HIDPPMessage, from id: UInt64) {
        guard running, let node = nodes[id] else { return }
        var message = report
        // Some Bluetooth devices report as 0 where 0xFF is expected.
        if node.hid.transport == .bluetooth, message.deviceIndex == 0 { message.deviceIndex = HIDPP.directDevice }
        guard let device = node.devices[message.deviceIndex] else {
            if message.showsDevicePresent { readLater(message.deviceIndex, of: node) }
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
            // In a receiver's slot another device may be paired by now, with its features at other indexes.
            if node.isReceiver { readLater(message.deviceIndex, of: node) } else { divertAgain(message.deviceIndex, of: node) }
        case nil: break
        }
    }

    /// The device lost its link and forgot its diverts, those of other programs included.
    private func divertAgain(_ index: UInt8, of node: Node) {
        later(Self.reconnectDelay, node.hid.id) { engine, node in
            guard let device = node.devices[index] else { return }
            engine.recheckHeld(device)
            device.outdated = true
            device.retries = 0
            engine.apply(to: device, of: node.hid.id)
            engine.refreshState()
        }
    }

    /// Reads a device that showed itself: one that was off or asleep before, or a slot's device after it reconnected.
    private func readLater(_ index: UInt8, of node: Node) {
        guard node.link != nil, node.isReceiver ? HIDPP.receiverSlots.contains(index) : index == HIDPP.directDevice,
              node.attempts[index, default: 0] < Self.maximumAttempts, node.pending.insert(index).inserted else { return }
        node.attempts[index, default: 0] += 1
        later(Self.reconnectDelay, node.hid.id) { engine, node in
            node.pending.remove(index)
            guard let link = node.link else { return }
            do throws(HIDPPFailure) {
                try engine.readDevice(at: index, of: node, over: link)
                engine.closeIfFinished(node)
            } catch {
                // Still waking up: asked again, within the same limit. What was known about the slot no longer counts.
                node.devices[index] = nil
                if error == .noAnswer { engine.readLater(index, of: node) }
            }
            engine.refreshState()
        }
    }
}
