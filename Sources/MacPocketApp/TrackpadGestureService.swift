import AppKit
import ApplicationServices
import Carbon
import Combine
import MacPocketCore

/// Recognizes taps on the contact stream's callback thread with an arbiter that has only taps enabled. One lock
/// owns the arbiter; only the finished tap crosses to the main actor, and a generation check drops taps queued
/// before a stop or reconfiguration.
final class TrackpadTapRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var arbiter = TrackpadGestureArbiter(configuration: .tapsOnly)
    private var generation = UUID()
    @MainActor private var receiver: (@MainActor (TrackpadTapGesture) -> Void)?

    @MainActor func configure(receive: @escaping @MainActor (TrackpadTapGesture) -> Void) {
        lock.lock()
        generation = UUID()
        arbiter = TrackpadGestureArbiter(configuration: .tapsOnly)
        lock.unlock()
        receiver = receive
    }

    @MainActor func stop() {
        lock.lock()
        generation = UUID()
        arbiter = TrackpadGestureArbiter(configuration: .tapsOnly)
        lock.unlock()
        receiver = nil
    }

    func process(device: UInt64, contacts: [SwitcherGestureContact]?, timestamp: Double) {
        lock.lock()
        let events = arbiter.process(device: device, contacts: contacts, timestamp: timestamp), epoch = generation
        lock.unlock()
        for case .tap(let tap, _) in events { deliver(tap, epoch: epoch) }
    }

    private func deliver(_ tap: TrackpadTapGesture, epoch: UUID) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let current = self.generation == epoch
            self.lock.unlock()
            if current { self.receiver?(tap) }
        }
    }
}

/// Trackpad taps for the Trackpad module. Listens to the shared contact stream only while the module runs and
/// the switch is on; the window switcher's swipes keep their own subscription.
@MainActor final class TrackpadGestureService: ObservableObject {
    static let shared = TrackpadGestureService()
    #if DEBUG
    private let moduleProbe = ModuleServiceProbe("TrackpadGestureService")
    #endif

    @Published var settings: TrackpadGestureSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save(to: defaults)
            refreshConflicts()
            reconfigure()
        }
    }
    @Published private(set) var trusted = AXIsProcessTrusted()
    @Published private(set) var listening = false
    @Published private(set) var conflicts: Set<TrackpadTapGesture> = []
    private(set) var moduleRunning = false
    private let defaults: UserDefaults
    private let stream: TrackpadContactStream
    private let executor: any InputActionPerforming
    private let usesHardware: Bool
    /// Seconds since the last physical left click (pressing the trackpad down).
    private let secondsSinceLeftClick: () -> Double
    private let relay = TrackpadTapRelay()
    private var activationObserver: NSObjectProtocol?

    init(defaults: UserDefaults = .standard, stream: TrackpadContactStream = .shared, executor: (any InputActionPerforming)? = nil,
         usesHardware: Bool = true,
         secondsSinceLeftClick: @escaping () -> Double = { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .leftMouseDown) }) {
        self.defaults = defaults
        self.secondsSinceLeftClick = secondsSinceLeftClick
        self.stream = stream
        self.executor = executor ?? SystemInputActions.shared
        self.usesHardware = usesHardware
        settings = TrackpadGestureSettings.load(from: defaults)
    }

    var isAvailable: Bool { stream.isAvailable }

    func start() {
        guard !moduleRunning else { return }
        moduleRunning = true
        activationObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshEnvironment() }
        }
        refreshEnvironment()
        reconfigure()
    }

    func stopForModule() {
        moduleRunning = false
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
        activationObserver = nil
        reconfigure()
    }

    func refreshEnvironment() {
        trusted = AXIsProcessTrusted()
        refreshConflicts()
    }

    func actionAvailable(_ action: MouseButtonAction) -> Bool { executor.isAvailable(action) }

    /// How long after the fingers lift a tap is delivered, at most (the stream hops to the main actor).
    static let clickLatency = 0.15

    private func refreshConflicts() {
        let preferences = TrackpadSystemGestures.preferenceDomains.map { domain -> [String: Any] in
            let key = TrackpadSystemGestures.threeFingerTapKey
            return CFPreferencesCopyAppValue(key as CFString, domain as CFString).map { [key: $0] } ?? [:]
        }
        conflicts = TrackpadSystemGestures.conflicts(with: settings, preferences: preferences)
    }

    private func reconfigure() {
        let wanted = moduleRunning && settings.enabled && stream.isAvailable
        guard wanted != listening else { return }
        if wanted {
            relay.configure { [weak self] tap in self?.handle(tap) }
            stream.subscribe(self, sink: { [relay] device, contacts, timestamp in relay.process(device: device, contacts: contacts, timestamp: timestamp) },
                             devicesChanged: { [weak self, relay] _ in relay.configure { tap in self?.handle(tap) } },
                             willSleep: { [relay] in relay.stop() })
        } else {
            stream.unsubscribe(self)
            relay.stop()
        }
        listening = wanted
    }

    /// Posting a click or keys needs Accessibility; without it the tap does nothing rather than half-working.
    func handle(_ tap: TrackpadTapGesture) {
        guard moduleRunning, settings.enabled, !usesHardware || (AXIsProcessTrusted() && !IsSecureEventInputEnabled()) else { return }
        // Pressing the trackpad down with three fingers is a click, not a tap: it already clicked, so a second
        // (synthetic) action would act twice, e.g. open a link in this tab and in a new one.
        guard secondsSinceLeftClick() > TrackpadGestureArbiter.maximumTapDuration + Self.clickLatency else { return }
        let binding = settings.binding(for: tap)
        guard binding.isExecutable, executor.isAvailable(binding.action) else { return }
        executor.perform(binding)
    }

    #if DEBUG
    func diagnosticProcess(device: UInt64, contacts: [SwitcherGestureContact]?, timestamp: Double) {
        relay.process(device: device, contacts: contacts, timestamp: timestamp)
    }
    var moduleDiagnosticResources: [String: Int] {
        ["observer": activationObserver == nil ? 0 : 1, "listening": listening ? 1 : 0]
    }
    #endif
}
