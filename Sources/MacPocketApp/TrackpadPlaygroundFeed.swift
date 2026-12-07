import AppKit
import MacPocketCore

/// A gesture the recognizer reported, with what it does in the app that was frontmost then and what happened to it.
struct TrackpadRecognizedGesture: Equatable, Sendable {
    enum Run: Equatable, Sendable {
        /// Nothing executable is assigned there.
        case nothing
        case ran
        case heldForTrial
        /// No Accessibility access, or secure input (a password field) is on.
        case notPermitted
        /// The action's tool or module is off.
        case actionOff
    }

    let preview: TrackpadGesturePreview
    let application: String?
    let run: Run
}

/// Thins contact frames on the contact stream's callback thread, before anything crosses to the main actor: a
/// frame the throttle drops costs one lock and no main-queue work. A generation check drops frames queued before
/// a stop.
final class TrackpadContactPreviewRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var throttles: [UInt64: TrackpadContactThrottle] = [:]
    private var generation = 0
    @MainActor private var receiver: (@MainActor (UInt64, [SwitcherGestureContact]) -> Void)?

    @MainActor func start(receive: @escaping @MainActor (UInt64, [SwitcherGestureContact]) -> Void) {
        reset()
        receiver = receive
    }

    @MainActor func stop() {
        reset()
        receiver = nil
    }

    /// Forgets every device's spacing and drops frames already queued.
    @MainActor func reset() {
        lock.lock()
        generation &+= 1
        throttles = [:]
        lock.unlock()
    }

    func process(device: UInt64, contacts: [SwitcherGestureContact]?, timestamp: Double) {
        lock.lock()
        var throttle = throttles[device] ?? TrackpadContactThrottle()
        let admitted = throttle.admit(contacts: contacts, timestamp: timestamp)
        throttles[device] = throttle
        let epoch = generation
        lock.unlock()
        guard admitted else { return }
        let frame = contacts ?? []
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let current = self.generation == epoch
            self.lock.unlock()
            if current { MainActor.assumeIsolated { self.receiver?(device, frame) } }
        }
    }
}

/// The fingers on every trackpad, for the trial panel's drawing. Subscribed to the contact stream only while
/// active, which the panel ties to being expanded on a visible page; inactive, it costs nothing per frame.
@MainActor final class TrackpadContactPreview: ObservableObject {
    /// Every device's fingers together, in the stream's coordinates (0...1, y growing upwards).
    @Published private(set) var contacts: [SwitcherGestureContact]
    /// Frames that reached the main actor since creation; the measure of what the panel costs.
    private(set) var deliveredFrames = 0
    private(set) var isActive = false
    private let stream: TrackpadContactStream
    private let relay = TrackpadContactPreviewRelay()
    private var byDevice: [UInt64: [SwitcherGestureContact]] = [:]

    init(stream: TrackpadContactStream = .shared, contacts: [SwitcherGestureContact] = []) {
        self.stream = stream
        self.contacts = contacts
    }

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        if active {
            relay.start { [weak self] device, frame in self?.receive(device: device, frame: frame) }
            stream.subscribe(self, sink: { [relay] device, contacts, timestamp in relay.process(device: device, contacts: contacts, timestamp: timestamp) },
                             devicesChanged: { [weak self] _ in self?.clear() },
                             willSleep: { [weak self] in self?.clear() })
        } else {
            stream.unsubscribe(self)
            relay.stop()
            clear()
        }
    }

    private func receive(device: UInt64, frame: [SwitcherGestureContact]) {
        deliveredFrames += 1
        byDevice[device] = frame.isEmpty ? nil : frame
        let combined = byDevice.keys.sorted().flatMap { byDevice[$0] ?? [] }
        if combined != contacts { contacts = combined }
    }

    private func clear() {
        relay.reset()
        byDevice = [:]
        if !contacts.isEmpty { contacts = [] }
    }
}

/// The last gesture the recognizer reported while the panel shows, with the app's name and icon looked up once.
@MainActor final class TrackpadGestureLog: ObservableObject {
    struct Entry: Equatable {
        let recognized: TrackpadRecognizedGesture
        let applicationName: String?
        let applicationURL: URL?
        /// Counts every report, so a repeated identical gesture is still a change.
        let sequence: Int
        /// A further step of the turn already shown: VoiceOver announced the turn when it began.
        let continuesTurn: Bool
    }

    @Published private(set) var last: Entry?
    private let service: TrackpadGestureService
    private var lastArrival: ContinuousClock.Instant?
    private var sequence = 0

    init(service: TrackpadGestureService, last: TrackpadRecognizedGesture? = nil) {
        self.service = service
        if let last { record(last, at: .now) }
    }

    func setActive(_ active: Bool) {
        if active {
            service.gestureObserver = { [weak self] gesture in self?.record(gesture, at: .now) }
        } else {
            service.gestureObserver = nil
        }
    }

    private func record(_ gesture: TrackpadRecognizedGesture, at arrival: ContinuousClock.Instant) {
        var preview = gesture.preview, continuesTurn = false
        if let previous = last?.recognized, previous.application == gesture.application, let lastArrival {
            preview = previous.preview.accumulating(preview, after: (arrival - lastArrival) / .seconds(1))
            continuesTurn = preview.repeats != gesture.preview.repeats
        }
        lastArrival = arrival
        sequence += 1
        let app = gesture.application.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }
        last = Entry(recognized: .init(preview: preview, application: gesture.application, run: gesture.run),
                     applicationName: app?.localizedName ?? gesture.application, applicationURL: app?.bundleURL, sequence: sequence,
                     continuesTurn: continuesTurn)
    }
}
