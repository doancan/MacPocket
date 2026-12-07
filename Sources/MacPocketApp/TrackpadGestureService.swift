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
/// The three-finger click is not a contact gesture: a left-button event tap (`TrackpadClickEventTap`) converts the
/// press, reading the live finger count the contact stream publishes. The tap exists only while the click slot has
/// an action, the module runs, the switch is on and Accessibility is trusted, and it outlives those conditions
/// only until a press it converted is released.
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
    /// The system refused the click tap; retried when settings change or MacPocket becomes active.
    @Published private(set) var clickTapFailed = false
    @Published private(set) var conflicts: Set<TrackpadGestureConflict> = []
    /// The system's three-finger drag is on: the three-finger click has no effect (no tap at all).
    @Published private(set) var systemThreeFingerDrag = false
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
    private let fingers: TrackpadFingerMonitor
    private let clickHandler: TrackpadClickHandler
    private var clickTap: (any TrackpadClickTapping)?
    /// Starts the click tap; nil means no tap can exist (tests without a stand-in).
    private let startClickTap: ((TrackpadClickHandler) -> (any TrackpadClickTapping)?)?
    private var frontmostObserver: NSObjectProtocol?
    /// Follows Accessibility while the click is wanted: the tap must go when trust is revoked.
    private var permissionTimer: Timer?

    init(defaults: UserDefaults = .standard, stream: TrackpadContactStream = .shared, executor: (any InputActionPerforming)? = nil,
         usesHardware: Bool = true,
         secondsSinceLeftClick: @escaping () -> Double = { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .leftMouseDown) },
         frontmostApplication: @escaping () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier },
         systemPreferences: @escaping () -> [[String: Any]] = TrackpadGestureService.readSystemPreferences,
         fingers: TrackpadFingerMonitor = TrackpadFingerMonitor(),
         secureInput: @escaping @Sendable () -> Bool = { IsSecureEventInputEnabled() },
         startClickTap: ((TrackpadClickHandler) -> (any TrackpadClickTapping)?)? = nil) {
        self.systemPreferences = systemPreferences
        self.fingers = fingers
        let performer = ClickActionForwarder()
        // Without hardware nothing is read from or posted to the system.
        clickHandler = usesHardware
            ? TrackpadClickHandler(fingers: fingers, secureInput: secureInput, perform: { binding in performer.forward(binding) },
                                   becameIdle: { performer.becameIdle() })
            : TrackpadClickHandler(fingers: fingers, secureInput: secureInput, perform: { binding in performer.forward(binding) },
                                   becameIdle: { performer.becameIdle() }, leftButtonIsDown: { true }, releaseMiddleButton: { _ in })
        self.startClickTap = startClickTap ?? (usesHardware ? { TrackpadClickEventTap.start(handler: $0) } : nil)
        self.defaults = defaults
        self.secondsSinceLeftClick = secondsSinceLeftClick
        self.frontmostApplication = frontmostApplication
        self.stream = stream
        self.executor = executor ?? SystemInputActions.shared
        self.usesHardware = usesHardware
        settings = TrackpadGestureSettings.load(from: defaults)
        performer.service = self
    }

    var isAvailable: Bool { stream.isAvailable }

    func start() {
        guard !moduleRunning else { return }
        moduleRunning = true
        activationObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.clickTapFailed = false
                self?.refreshEnvironment()
            }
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
        let nowTrusted = AXIsProcessTrusted()
        if nowTrusted != trusted { trusted = nowTrusted }
        refreshConflicts()
        // The system's three-finger drag may have changed while MacPocket was in the background.
        reconfigure()
    }

    func actionAvailable(_ action: MouseButtonAction) -> Bool { executor.isAvailable(action) }

    /// How long after the fingers lift a tap is delivered, at most (the stream hops to the main actor).
    static let clickLatency = 0.15

    private func refreshConflicts() {
        let preferences = systemPreferences()
        let drag = TrackpadSystemGestures.threeFingerDragIsOn(preferences)
        if drag != systemThreeFingerDrag { systemThreeFingerDrag = drag }
        conflicts = TrackpadSystemGestures.conflicts(with: settings, preferences: preferences, switcher: .load(defaults))
    }

    nonisolated static func readSystemPreferences() -> [[String: Any]] {
        TrackpadSystemGestures.preferenceDomains.map { domain in
            TrackpadSystemGestures.keys.reduce(into: [:]) { values, key in
                values[key] = CFPreferencesCopyAppValue(key as CFString, domain as CFString)
            }
        }
    }

    /// Subscribes, unsubscribes or swaps the recognizer so that it always matches the settings. The click needs
    /// the stream too, for its finger counts, even when no contact gesture has an action.
    private func reconfigure() {
        let available = moduleRunning && stream.isAvailable
        let wanted = available ? settings.arbiterConfiguration() : nil
        if wanted != activeConfiguration {
            activeConfiguration = wanted
            if let wanted { relay.configure(wanted) { [weak self] event in self?.handle(event) } } else { relay.stop() }
        }
        let needsStream = wanted != nil || (available && settings.convertsClicks(systemThreeFingerDrag: systemThreeFingerDrag))
        if needsStream, !listening {
            stream.subscribe(self, sink: { [relay, fingers] device, contacts, timestamp in
                                 fingers.record(device: device, contacts: contacts)
                                 relay.process(device: device, contacts: contacts, timestamp: timestamp)
                             },
                             devicesChanged: { [weak self] _ in self?.restartRecognizer() },
                             willSleep: { [relay, fingers] in
                                 relay.stop()
                                 fingers.reset()
                             })
            listening = true
        } else if !needsStream, listening {
            stream.unsubscribe(self)
            fingers.reset()
            listening = false
        }
        configureClickTap()
    }

    private func restartRecognizer() {
        fingers.reset()
        guard let activeConfiguration else { return }
        relay.configure(activeConfiguration) { [weak self] event in self?.handle(event) }
    }

    // MARK: - Three-finger click

    /// Creates or removes the click tap and publishes what it reads. A tap holding a converted press stays until
    /// that press is released (`clickReleased`), so a middle-button down never goes without its up.
    private func configureClickTap() {
        let wanted = moduleRunning && settings.convertsClicks(systemThreeFingerDrag: systemThreeFingerDrag) && startClickTap != nil && stream.isAvailable
        if wanted, permissionTimer == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refreshTrust() } }
            timer.tolerance = 0.3
            RunLoop.main.add(timer, forMode: .common)
            permissionTimer = timer
        } else if !wanted {
            permissionTimer?.invalidate()
            permissionTimer = nil
        }
        publishClickSnapshot()
        let active = wanted && (trusted || !usesHardware)
        if active, clickTap == nil, !clickTapFailed, let startClickTap {
            if let created = startClickTap(clickHandler) {
                clickTap = created
                observeFrontmost(true)
            } else {
                clickTapFailed = true
            }
        } else if !active, let clickTap, clickHandler.isIdle {
            clickTap.stop()
            clickHandler.attach(nil)
            self.clickTap = nil
            observeFrontmost(false)
        }
        if !wanted, clickTapFailed { clickTapFailed = false }
    }

    private func refreshTrust() {
        let nowTrusted = AXIsProcessTrusted()
        guard nowTrusted != trusted else { return }
        trusted = nowTrusted
        clickTapFailed = false
        configureClickTap()
    }

    private func publishClickSnapshot() {
        let slots = [settings.bindings[TrackpadGesture.threeFingerClick.rawValue]]
            + settings.profiles.values.map { $0[TrackpadGesture.threeFingerClick.rawValue] }
        let actions = Set(slots.compactMap { $0?.action }.filter { $0 != .native })
        clickHandler.publish(.init(settings: settings, systemThreeFingerDrag: systemThreeFingerDrag, application: frontmostApplication(),
                                   availableActions: actions.filter { executor.isAvailable($0) },
                                   accepting: moduleRunning && (trusted || !usesHardware)))
    }

    private func observeFrontmost(_ observe: Bool) {
        if let frontmostObserver { NSWorkspace.shared.notificationCenter.removeObserver(frontmostObserver) }
        frontmostObserver = nil
        guard observe else { return }
        frontmostObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.publishClickSnapshot() }
        }
    }

    /// A converted press runs its action here, on the main actor, if the click is still wanted.
    fileprivate func performClick(_ binding: MouseButtonBinding) {
        guard moduleRunning, settings.enabled, executor.isAvailable(binding.action) else { return }
        executor.perform(binding)
    }

    /// The tap released its last converted press: remove it now if it is no longer wanted.
    fileprivate func clickReleased() { configureClickTap() }

    /// Posting a click or keys needs Accessibility; without it the gesture does nothing rather than half-working.
    /// The frontmost app is read here, when the gesture fires, so its profile or exclusion applies.
    func handle(_ event: TrackpadGestureEvent) {
        guard moduleRunning, settings.enabled, !usesHardware || (AXIsProcessTrusted() && !IsSecureEventInputEnabled()) else { return }
        // Pressing the trackpad down with three fingers is a click, not a tap: it already clicked, so a second
        // (synthetic) action would act twice, e.g. open a link in this tab and in a new one.
        // The click tap's own record covers a press it converted or swallowed, whatever the system state reports.
        let window = TrackpadGestureArbiter.maximumTapDuration + Self.clickLatency
        if case .tap = event, secondsSinceLeftClick() <= window || clickHandler.secondsSinceConversion <= window { return }
        guard let command = settings.command(for: event, application: frontmostApplication()),
              executor.isAvailable(command.binding.action) else { return }
        // Rotation steps arrive as one event; the performer counts identical waiting requests into one.
        for _ in 0..<command.repeats { executor.perform(command.binding) }
    }

    #if DEBUG
    func diagnosticProcess(device: UInt64, contacts: [SwitcherGestureContact]?, timestamp: Double) {
        relay.process(device: device, contacts: contacts, timestamp: timestamp)
    }
    /// Feeds a constructed (never posted) event through the click tap's handler, as the tap thread would.
    func diagnosticClick(_ type: CGEventType, _ event: CGEvent) -> CGEvent? { clickHandler.handle(type, event) }
    var moduleDiagnosticResources: [String: Int] {
        ["observer": activationObserver == nil ? 0 : 1, "listening": listening ? 1 : 0, "recognizer": activeConfiguration == nil ? 0 : 1,
         "clickTap": clickTap == nil ? 0 : 1, "clickHeld": clickHandler.isIdle ? 0 : 1, "clickTimer": permissionTimer?.isValid == true ? 1 : 0,
         "frontmostObserver": frontmostObserver == nil ? 0 : 1]
    }
    #endif
}

/// Carries the tap thread's calls to the service on the main actor. Set once, before the tap can exist.
private final class ClickActionForwarder: @unchecked Sendable {
    @MainActor weak var service: TrackpadGestureService?

    func forward(_ binding: MouseButtonBinding) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.service?.performClick(binding) } }
    }

    func becameIdle() {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.service?.clickReleased() } }
    }
}
