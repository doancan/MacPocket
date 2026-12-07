import AppKit
import Darwin
import MacPocketCore

@MainActor protocol SwitcherGestureMonitoring: AnyObject {
    var isAvailable: Bool { get }
    var isRunning: Bool { get }
    func configure(options: SwitcherGestureOptions,receive: @escaping @MainActor (SwitcherGestureEvent) -> Void)
    func stop()
}

/// The window switcher's subscription to the shared trackpad contact stream. Stopping drops only this
/// subscription: other subscribers (trackpad taps) keep receiving frames.
@MainActor final class TrackpadSwipeMonitor: SwitcherGestureMonitoring {
    static let shared = TrackpadSwipeMonitor()
    private let stream: TrackpadContactStream
    private let relay: TrackpadGestureRelay
    private var options: SwitcherGestureOptions?
    private var receiver: (@MainActor (SwitcherGestureEvent) -> Void)?
    private var subscribed = false

    init(stream: TrackpadContactStream = .shared,relay: TrackpadGestureRelay = .shared) {
        self.stream = stream
        self.relay = relay
    }

    var isAvailable: Bool { stream.isAvailable }
    var isRunning: Bool { subscribed && stream.isRunning }

    func configure(options: SwitcherGestureOptions,receive: @escaping @MainActor (SwitcherGestureEvent) -> Void) {
        stop()
        guard options.enabled,stream.isAvailable else { return }
        self.options = options
        receiver = receive
        subscribed = true
        stream.subscribe(self,sink: { [relay] device,contacts,_ in relay.process(device: device,contacts: contacts) },
                         devicesChanged: { [weak self] devices in self?.devicesChanged(devices) },
                         willSleep: { [relay] in
                             relay.cancelForHardwareChange()
                             relay.stop()
                         })
    }

    func stop() {
        // Invalidate queued main-thread deliveries before unsubscribing. A late callback cannot reopen UI.
        stream.unsubscribe(self)
        subscribed = false
        options = nil
        receiver = nil
        relay.stop()
    }

    private func devicesChanged(_ devices: Set<UInt64>) {
        guard let options,let receiver else { return }
        // Losing hardware cancels an owned HUD; it must never look like an intentional finger lift.
        relay.cancelForHardwareChange()
        relay.configure(options: options,devices: devices,receive: receiver)
    }
}

/// Fans frames from the multitouch callback thread out to every subscriber. Sinks run on that thread, so they
/// only copy values and hop to the main actor themselves.
final class TrackpadContactHub: @unchecked Sendable {
    typealias Sink = @Sendable (_ device: UInt64,_ contacts: [SwitcherGestureContact]?,_ timestamp: Double) -> Void
    static let shared = TrackpadContactHub()
    // `sinks` and `delivery` are only read and written under `lock`. `delivery` is rebuilt whenever `sinks` changes,
    // so a frame takes one reference to it under the lock instead of copying the dictionary's values.
    private let lock = NSLock()
    private var sinks: [ObjectIdentifier: Sink] = [:]
    private var delivery: [Sink] = []

    func set(_ sink: Sink?,for owner: ObjectIdentifier) {
        lock.lock()
        sinks[owner] = sink
        delivery = Array(sinks.values)
        lock.unlock()
    }

    func deliver(device: UInt64,contacts: [SwitcherGestureContact]?,timestamp: Double) {
        lock.lock()
        let current = delivery
        lock.unlock()
        for sink in current { sink(device,contacts,timestamp) }
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return sinks.count
    }
}

/// Starts and stops the multitouch devices for the stream. The real driver loads the private framework at
/// runtime; tests use a fake.
@MainActor protocol MultitouchDeviceDriving: AnyObject {
    var isAvailable: Bool { get }
    /// The devices present now, without starting them.
    func deviceKeys() -> Set<UInt64>
    /// Registers the frame callback on every present device and starts it; returns their keys.
    func startDevices() -> Set<UInt64>
    func stopDevices()
    func observeHardware(willSleep: @escaping @MainActor () -> Void,changed: @escaping @MainActor (_ force: Bool) -> Void)
    func stopObservingHardware()
}

/// One stream of trackpad contact frames shared by every feature that reads the trackpad: the devices run
/// while at least one subscriber is present and stop with the last one. A subscriber joining a running stream
/// does not restart it, so the others never see a hardware-change cancel.
@MainActor final class TrackpadContactStream {
    static let shared = TrackpadContactStream(driver: MultitouchSupportDriver(),hub: .shared)
    private struct Subscriber {
        let devicesChanged: @MainActor (Set<UInt64>) -> Void
        let willSleep: @MainActor () -> Void
    }
    private let driver: any MultitouchDeviceDriving
    private let hub: TrackpadContactHub
    private var subscribers: [ObjectIdentifier: Subscriber] = [:]
    private var devices: Set<UInt64> = []

    init(driver: any MultitouchDeviceDriving,hub: TrackpadContactHub) {
        self.driver = driver
        self.hub = hub
    }

    var isAvailable: Bool { driver.isAvailable }
    var isRunning: Bool { !devices.isEmpty }
    var subscriberCount: Int { subscribers.count }

    func subscribe(_ owner: AnyObject,sink: @escaping TrackpadContactHub.Sink,devicesChanged: @escaping @MainActor (Set<UInt64>) -> Void,
                   willSleep: @escaping @MainActor () -> Void) {
        guard driver.isAvailable else { return }
        let key = ObjectIdentifier(owner)
        let first = subscribers.isEmpty
        subscribers[key] = Subscriber(devicesChanged: devicesChanged,willSleep: willSleep)
        hub.set(sink,for: key)
        if first {
            driver.observeHardware(willSleep: { [weak self] in self?.sleep() },changed: { [weak self] force in self?.refresh(force: force) })
            refresh(force: true)
        } else {
            devicesChanged(devices)
        }
    }

    func unsubscribe(_ owner: AnyObject) {
        let key = ObjectIdentifier(owner)
        hub.set(nil,for: key)
        guard subscribers.removeValue(forKey: key) != nil,subscribers.isEmpty else { return }
        driver.stopObservingHardware()
        driver.stopDevices()
        devices = []
    }

    private func sleep() {
        for subscriber in subscribers.values { subscriber.willSleep() }
        driver.stopDevices()
        devices = []
    }

    private func refresh(force: Bool) {
        guard !subscribers.isEmpty else { return }
        guard force || driver.deviceKeys() != devices else { return }
        driver.stopDevices()
        devices = driver.startDevices()
        for subscriber in subscribers.values { subscriber.devicesChanged(devices) }
    }

#if DEBUG
    var diagnosticResources: [String: Int] {
        ["subscribers": subscribers.count,"devices": devices.count,"sinks": hub.count]
    }
#endif
}

/// Optional raw multi-touch input. Private framework symbols are loaded at runtime and checked;
/// absence disables the stream. It observes contacts, without suppressing macOS gestures.
@MainActor final class MultitouchSupportDriver: MultitouchDeviceDriving {
    private typealias ContactCallback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UInt, Double, UInt) -> Void
    private typealias CreateList = @convention(c) () -> Unmanaged<CFArray>?
    private typealias Register = @convention(c) (UnsafeMutableRawPointer, ContactCallback) -> Void
    private typealias Start = @convention(c) (UnsafeMutableRawPointer, Int32) -> Void
    private typealias Stop = @convention(c) (UnsafeMutableRawPointer) -> Void
    private struct Symbols {
        let createList: CreateList
        let register: Register
        let unregister: Register
        let start: Start
        let stop: Stop
    }
    private let symbols: Symbols? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport",RTLD_NOW) else { return nil }
        guard let createList = dlsym(handle,"MTDeviceCreateList"),let register = dlsym(handle,"MTRegisterContactFrameCallback"),
              let unregister = dlsym(handle,"MTUnregisterContactFrameCallback"),let start = dlsym(handle,"MTDeviceStart"),let stop = dlsym(handle,"MTDeviceStop") else {
            dlclose(handle)
            return nil
        }
        return Symbols(createList: unsafeBitCast(createList,to: CreateList.self),register: unsafeBitCast(register,to: Register.self),
                       unregister: unsafeBitCast(unregister,to: Register.self),start: unsafeBitCast(start,to: Start.self),stop: unsafeBitCast(stop,to: Stop.self))
    }()
    private var deviceList: CFArray?
    private var devices: [UnsafeMutableRawPointer] = []
    private let hardwareObservation = TrackpadHardwareObservation()

    var isAvailable: Bool { symbols != nil }

    func deviceKeys() -> Set<UInt64> { Set(Self.pointers(symbols?.createList()?.takeRetainedValue()).map(Self.key)) }

    func startDevices() -> Set<UInt64> {
        guard let symbols else { return [] }
        let list = symbols.createList()?.takeRetainedValue()
        deviceList = list
        devices = Self.pointers(list)
        for device in devices { symbols.register(device,contactCallback);symbols.start(device,0) }
        return Set(devices.map(Self.key))
    }

    func stopDevices() {
        if let symbols { for device in devices { symbols.unregister(device,contactCallback);symbols.stop(device) } }
        devices = []
        deviceList = nil
    }

    func observeHardware(willSleep: @escaping @MainActor () -> Void,changed: @escaping @MainActor (Bool) -> Void) {
        hardwareObservation.start(willSleep: willSleep,receive: changed)
    }

    func stopObservingHardware() { hardwareObservation.stop() }

    private static func pointers(_ list: CFArray?) -> [UnsafeMutableRawPointer] {
        list.map { list in
            (0..<CFArrayGetCount(list)).compactMap { CFArrayGetValueAtIndex(list,$0).map { UnsafeMutableRawPointer(mutating: $0) } }
        } ?? []
    }

    private static func key(_ device: UnsafeMutableRawPointer) -> UInt64 { UInt64(UInt(bitPattern: device)) }
}

private let contactCallback: @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UInt, Double, UInt) -> Void = { device,touches,count,timestamp,_ in
    guard let device else { return }
    TrackpadContactHub.shared.deliver(device: UInt64(UInt(bitPattern: device)),
                                      contacts: TrackpadContactDecoder.decode(touches: touches,count: Int(clamping: count)),timestamp: timestamp)
}

/// Private MTTouch ABI: 96-byte records, path identity at 16, state at 20, normalized XY at 32/36.
/// Stage 3 makes contact, 4 stays touching; stage 5 is already breaking contact.
/// This bounded, synchronous copy never sends raw contact memory to the main queue.
enum TrackpadContactDecoder {
    static func decode(touches: UnsafeRawPointer?,count: Int) -> [SwitcherGestureContact]? {
        guard (0...10).contains(count) else { return nil }
        if count == 0 { return [] }
        guard let touches else { return nil }
        var result: [SwitcherGestureContact] = []
        result.reserveCapacity(count)
        for index in 0..<count {
            let base = touches + index * 96,state = base.loadUnaligned(fromByteOffset: 20,as: Int32.self)
            guard (0...7).contains(state) else { return nil }
            guard state == 3 || state == 4 else { continue }
            result.append(.init(id: base.loadUnaligned(fromByteOffset: 16,as: Int32.self),
                                x: Double(base.loadUnaligned(fromByteOffset: 32,as: Float.self)),
                                y: Double(base.loadUnaligned(fromByteOffset: 36,as: Float.self))))
        }
        return result
    }
}

/// One lock owns the recognizer and enqueue order. Only copied values cross threads. Receiver access
/// is main-actor isolated; a generation check drops work queued before stop/reconfiguration.
final class TrackpadGestureRelay: @unchecked Sendable {
    static let shared = TrackpadGestureRelay()
    private let lock = NSLock()
    private var generation = UUID()
    private var devices: Set<UInt64> = []
    private var tracker = SwitcherGestureTracker(options: .init())
    @MainActor private var receiver: (@MainActor (SwitcherGestureEvent) -> Void)?
    @MainActor private var deliveredGestureID: UUID?
    @MainActor func configure(options: SwitcherGestureOptions,devices: Set<UInt64>,receive: @escaping @MainActor (SwitcherGestureEvent) -> Void) {
        lock.lock()
        generation = UUID()
        self.devices = devices
        tracker = .init(options: options)
        lock.unlock()
        deliveredGestureID = nil
        receiver = receive
    }
    @MainActor func stop() {
        lock.lock()
        generation = UUID()
        devices = []
        tracker = .init(options: .init())
        lock.unlock()
        receiver = nil
        deliveredGestureID = nil
    }
    @MainActor func cancelForHardwareChange() {
        lock.lock()
        generation = UUID()
        for device in devices { _ = tracker.process(device: device,contacts: nil) }
        lock.unlock()
        let id = deliveredGestureID
        deliveredGestureID = nil
        if let id { receiver?(.cancelled(id: id)) }
    }
    func process(device: UInt64,contacts: [SwitcherGestureContact]?) {
        lock.lock()
        defer { lock.unlock() }
        guard devices.contains(device) else { return }
        let events = tracker.process(device: device,contacts: contacts),epoch = generation
        guard !events.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let current = self.generation == epoch
            self.lock.unlock()
            guard current else { return }
            for event in events {
                switch event {
                case .step(let id,_,_,_): self.deliveredGestureID = id
                case .ended(let id),.cancelled(let id):
                    if self.deliveredGestureID == id { self.deliveredGestureID = nil }
                }
                self.receiver?(event)
            }
        }
    }
}
