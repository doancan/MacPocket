import AppKit
import ApplicationServices
import Carbon
import Combine
import MacPocketCore

/// Recognizes gestures on the contact stream's callback thread. One lock owns the arbiter; only finished gestures
/// cross to the main actor, and a generation check drops gestures queued before a stop or reconfiguration.
final class TrackpadGestureEventRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var arbiter: TrackpadGestureArbiter?
    private var generation = UUID()
    @MainActor private var receiver: (@MainActor (TrackpadGestureEvent) -> Void)?

    /// A fresh arbiter: a gesture already under way when it is replaced never fires.
    @MainActor func configure(_ configuration: TrackpadGestureArbiter.Configuration, receive: @escaping @MainActor (TrackpadGestureEvent) -> Void) {
        lock.lock()
        generation = UUID()
        arbiter = TrackpadGestureArbiter(configuration: configuration)
        lock.unlock()
        receiver = receive
    }

    @MainActor func stop() {
        lock.lock()
        generation = UUID()
        arbiter = nil
        lock.unlock()
        receiver = nil
    }

    func process(device: UInt64, contacts: [SwitcherGestureContact]?, timestamp: Double) {
        lock.lock()
        let events = arbiter?.process(device: device, contacts: contacts, timestamp: timestamp) ?? [], epoch = generation
        lock.unlock()
        for event in events { deliver(event, epoch: epoch) }
    }

    private func deliver(_ event: TrackpadGestureEvent, epoch: UUID) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let current = self.generation == epoch
            self.lock.unlock()
            if current { self.receiver?(event) }
        }
    }
}

/// Trackpad gestures for the Trackpad module. Listens to the shared contact stream only while the module runs, the
/// switch is on and some gesture has an action; the window switcher's swipes keep their own subscription.
///
/// The arbiter assumes the default trackpad aspect (`TrackpadGestureArbiter.Configuration.defaultAspect`): the
/// multitouch driver reports no surface size without one more private call per device, and a few percent of
/// aspect only shifts where rotation and pinch are told apart.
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
    @Published private(set) var conflicts: Set<TrackpadGestureConflict> = []
    private(set) var moduleRunning = false
    /// The recognizer the relay runs now; nil while not listening.
    private(set) var activeConfiguration: TrackpadGestureArbiter.Configuration?
    private let defaults: UserDefaults
    private let stream: TrackpadContactStream
    private let executor: any InputActionPerforming
    private let usesHardware: Bool
    /// Seconds since the last physical left click (pressing the trackpad down).
    private let secondsSinceLeftClick: () -> Double
    /// Bundle identifier of the frontmost app, read when a gesture fires.
    private let frontmostApplication: () -> String?
    /// The trackpad preference domains' values of `TrackpadSystemGestures.keys`, one dictionary per domain.
    private let systemPreferences: () -> [[String: Any]]
    private let relay = TrackpadGestureEventRelay()
    private var activationObserver: NSObjectProtocol?

    init(defaults: UserDefaults = .standard, stream: TrackpadContactStream = .shared, executor: (any InputActionPerforming)? = nil,
         usesHardware: Bool = true,
         secondsSinceLeftClick: @escaping () -> Double = { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .leftMouseDown) },
         frontmostApplication: @escaping () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier },
         systemPreferences: @escaping () -> [[String: Any]] = TrackpadGestureService.readSystemPreferences) {
        self.systemPreferences = systemPreferences
        self.defaults = defaults
        self.secondsSinceLeftClick = secondsSinceLeftClick
        self.frontmostApplication = frontmostApplication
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
        conflicts = TrackpadSystemGestures.conflicts(with: settings, preferences: systemPreferences(), switcher: .load(defaults))
    }

    nonisolated static func readSystemPreferences() -> [[String: Any]] {
        TrackpadSystemGestures.preferenceDomains.map { domain in
            TrackpadSystemGestures.keys.reduce(into: [:]) { values, key in
                values[key] = CFPreferencesCopyAppValue(key as CFString, domain as CFString)
            }
        }
    }

    /// Subscribes, unsubscribes or swaps the recognizer so that it always matches the settings.
    private func reconfigure() {
        let wanted = moduleRunning && stream.isAvailable ? settings.arbiterConfiguration() : nil
        guard wanted != activeConfiguration else { return }
        activeConfiguration = wanted
        guard let wanted else {
            stream.unsubscribe(self)
            relay.stop()
            listening = false
            return
        }
        relay.configure(wanted) { [weak self] event in self?.handle(event) }
        guard !listening else { return }
        stream.subscribe(self, sink: { [relay] device, contacts, timestamp in relay.process(device: device, contacts: contacts, timestamp: timestamp) },
                         devicesChanged: { [weak self] _ in self?.restartRecognizer() },
                         willSleep: { [relay] in relay.stop() })
        listening = true
    }

    private func restartRecognizer() {
        guard let activeConfiguration else { return }
        relay.configure(activeConfiguration) { [weak self] event in self?.handle(event) }
    }

    /// Posting a click or keys needs Accessibility; without it the gesture does nothing rather than half-working.
    /// The frontmost app is read here, when the gesture fires, so its profile or exclusion applies.
    func handle(_ event: TrackpadGestureEvent) {
        guard moduleRunning, settings.enabled, !usesHardware || (AXIsProcessTrusted() && !IsSecureEventInputEnabled()) else { return }
        // Pressing the trackpad down with three fingers is a click, not a tap: it already clicked, so a second
        // (synthetic) action would act twice, e.g. open a link in this tab and in a new one.
        if case .tap = event, secondsSinceLeftClick() <= TrackpadGestureArbiter.maximumTapDuration + Self.clickLatency { return }
        guard let command = settings.command(for: event, application: frontmostApplication()),
              executor.isAvailable(command.binding.action) else { return }
        // Rotation steps arrive as one event; the performer counts identical waiting requests into one.
        for _ in 0..<command.repeats { executor.perform(command.binding) }
    }

    #if DEBUG
    func diagnosticProcess(device: UInt64, contacts: [SwitcherGestureContact]?, timestamp: Double) {
        relay.process(device: device, contacts: contacts, timestamp: timestamp)
    }
    var moduleDiagnosticResources: [String: Int] {
        ["observer": activationObserver == nil ? 0 : 1, "listening": listening ? 1 : 0, "recognizer": activeConfiguration == nil ? 0 : 1]
    }
    #endif
}
