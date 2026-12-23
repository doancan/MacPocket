import AppKit
import ApplicationServices
import Carbon
import Combine
import MacPocketCore
import MacPocketWindowSwitcher
import MacPocketUI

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

    /// Returns the arbiter's reading of the device's touch after this frame; nil while no arbiter runs.
    @discardableResult
    func process(device: UInt64, contacts: [SwitcherGestureContact]?, timestamp: Double) -> TrackpadSessionClaim? {
        lock.lock()
        let events = arbiter?.process(device: device, contacts: contacts, timestamp: timestamp) ?? [], epoch = generation
        let claim = arbiter?.claim(device: device)
        lock.unlock()
        for event in events { deliver(event, epoch: epoch) }
        return claim
    }

    /// The device's current touch runs no `gesture`: the motion went to macOS. Called on the motion tap's thread.
    func silence(_ gesture: TrackpadSessionClaim, device: UInt64) {
        lock.lock()
        arbiter?.silence(gesture, device: device)
        lock.unlock()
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
/// The three-finger click is not a contact gesture: a left-button event tap (`TrackpadClickHandler` on a
/// `TrackpadEventTap`) converts the press, reading the live finger count the contact stream publishes. The tap exists only while the click slot has
/// an action, the module runs, the switch is on and Accessibility is trusted, and it outlives those conditions
/// only until a press it converted is released.
///
/// Holding back macOS's own zoom and Spaces swipe is a second tap (`TrackpadMotionHandler` on a
/// `TrackpadEventTap`), on gesture events only. It exists while one of those options is on with its motion
/// assigned, the module runs, the switch is on and Accessibility is trusted, and goes at once otherwise: the
/// receiver of a sequence it held back never saw its start, so nothing waits for an end (ADR 0013).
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
    /// The system refused the motion tap; retried like the click tap.
    @Published private(set) var motionTapFailed = false
    @Published private(set) var conflicts: Set<TrackpadGestureConflict> = []
    /// The system's three-finger drag is on: the three-finger click has no effect (no tap at all).
    @Published private(set) var systemThreeFingerDrag = false
    /// Every gesture, the click tap and the motion tap are off until it ends; stored apart from the settings.
    @Published private(set) var pause: TrackpadGesturePause?
    private(set) var moduleRunning = false
    /// The Trackpad page's trial panel: recognized gestures are shown there and nothing runs, neither a gesture's
    /// action nor the three-finger click, and macOS's own motions pass. Memory only; off when the module stops and
    /// when the panel is collapsed or its page or window closes.
    @Published var trialMode = false {
        didSet { if trialMode != oldValue { publishSnapshots() } }
    }
    /// Sees every gesture the recognizer reports while the module runs with the switch on, with what it does in the
    /// frontmost app, whether or not it runs. Set by the trial panel while it shows.
    var gestureObserver: (@MainActor (TrackpadRecognizedGesture) -> Void)?
    /// The recognizer the relay runs now; nil while not listening.
    private(set) var activeConfiguration: TrackpadGestureArbiter.Configuration?
    private let defaults: UserDefaults
    private var settingsObserver: AnyCancellable?
    private let stream: TrackpadContactStream
    private let executor: any InputActionPerforming
    private let usesHardware: Bool
    /// Seconds since the last physical left click (pressing the trackpad down).
    private let secondsSinceLeftClick: () -> Double
    /// Bundle identifier of the frontmost app, read when a gesture fires.
    private let frontmostApplication: () -> String?
    /// The trackpad preference domains' values of `TrackpadSystemGestures.keys`, one dictionary per domain.
    private let systemPreferences: () -> [[String: Any]]
    private let relay: TrackpadGestureEventRelay
    private var activationObserver: NSObjectProtocol?
    private let fingers: TrackpadFingerMonitor
    private let clickHandler: TrackpadClickHandler
    private var clickTap: (any TrackpadEventTapping)?
    /// Starts the click tap; nil means no tap can exist (tests without a stand-in).
    private let startClickTap: ((TrackpadClickHandler) -> (any TrackpadEventTapping)?)?
    private let motionHandler: TrackpadMotionHandler
    private var motionTap: (any TrackpadEventTapping)?
    /// Starts the motion tap; nil means no tap can exist (tests without a stand-in).
    private let startMotionTap: ((TrackpadMotionHandler) -> (any TrackpadEventTapping)?)?
    private var frontmostObserver: NSObjectProtocol?
    /// Follows Accessibility while a tap is wanted: a tap must go when trust is revoked.
    private var permissionWatch: AnyCancellable?
    private let now: () -> Date
    /// Played after a recognized gesture ran its action, when the person asked for it.
    private let gestureFeedback: @MainActor @Sendable () -> Void
    /// What a profile's tab and sidebar commands run in its app, for the page; never another app's menus without hardware.
    let commandPreviewer: any TrackpadCommandPreviewing
    /// Ends a timed pause: one timer at its end, only while the module runs.
    private var pauseTimer: Timer?
    /// A timer does not count time asleep, so a pause that ended during sleep is noticed on wake.
    private var wakeObserver: NSObjectProtocol?
    /// Whether the frontmost app's focused window is full screen; nil when that cannot be read.
    private let frontmostIsFullScreen: @MainActor @Sendable () async -> Bool?
    /// Shows the full-screen tip's text.
    private let showTip: @MainActor @Sendable (String) -> Void
    /// A full-screen check for the tip is under way; offers meanwhile are dropped.
    private var tipCheckRunning = false

    init(defaults: UserDefaults = .standard, stream: TrackpadContactStream = .shared, executor: (any InputActionPerforming)? = nil,
         usesHardware: Bool = true,
         secondsSinceLeftClick: @escaping () -> Double = { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .leftMouseDown) },
         frontmostApplication: @escaping () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier },
         systemPreferences: @escaping () -> [[String: Any]] = TrackpadGestureService.readSystemPreferences,
         fingers: TrackpadFingerMonitor = TrackpadFingerMonitor(),
         secureInput: @escaping @Sendable () -> Bool = { IsSecureEventInputEnabled() },
         startClickTap: ((TrackpadClickHandler) -> (any TrackpadEventTapping)?)? = nil,
         startMotionTap: ((TrackpadMotionHandler) -> (any TrackpadEventTapping)?)? = nil,
         now: @escaping () -> Date = Date.init,
         gestureFeedback: (@MainActor @Sendable () -> Void)? = nil,
         commandPreviewer: (any TrackpadCommandPreviewing)? = nil,
         frontmostIsFullScreen: (@MainActor @Sendable () async -> Bool?)? = nil,
         showTip: (@MainActor @Sendable (String) -> Void)? = nil) {
        let readsWindow: @MainActor @Sendable () async -> Bool? = { await TrackpadGestureService.readFrontmostIsFullScreen() }
        let unknown: @MainActor @Sendable () async -> Bool? = { nil }
        self.frontmostIsFullScreen = frontmostIsFullScreen ?? (usesHardware ? readsWindow : unknown)
        self.showTip = showTip ?? { PocketToast.show($0, symbol: "command", duration: .seconds(4)) }
        self.systemPreferences = systemPreferences
        self.commandPreviewer = commandPreviewer ?? (usesHardware ? AppCommandPreviewer() : InertTrackpadCommandPreviewer())
        self.now = now
        let haptic: @MainActor @Sendable () -> Void = { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        let silent: @MainActor @Sendable () -> Void = {}
        self.gestureFeedback = gestureFeedback ?? (usesHardware ? haptic : silent)
        self.fingers = fingers
        let performer = ClickActionForwarder()
        // Without hardware nothing is read from or posted to the system.
        clickHandler = usesHardware
            ? TrackpadClickHandler(fingers: fingers, secureInput: secureInput, perform: { binding in performer.forward(binding) },
                                   becameIdle: { performer.becameIdle() })
            : TrackpadClickHandler(fingers: fingers, secureInput: secureInput, perform: { binding in performer.forward(binding) },
                                   becameIdle: { performer.becameIdle() }, leftButtonIsDown: { true }, releaseMiddleButton: { _ in })
        self.startClickTap = startClickTap ?? (usesHardware ? { TrackpadEventTap.start(handler: $0, events: TrackpadClickHandler.events, name: "MacPocket trackpad click tap") } : nil)
        let relay = TrackpadGestureEventRelay()
        self.relay = relay
        let silence: @Sendable (UInt64, TrackpadSystemMotion) -> Void = { device, motion in relay.silence(motion.claim, device: device) }
        let offerTip: @Sendable () -> Void = { performer.offerTip() }
        motionHandler = usesHardware
            ? TrackpadMotionHandler(fingers: fingers, now: fingers.now, secureInput: secureInput, silence: silence, offerTip: offerTip)
            : TrackpadMotionHandler(fingers: fingers, now: fingers.now, secureInput: secureInput, commandDown: { false }, silence: silence,
                                    offerTip: offerTip)
        self.startMotionTap = startMotionTap
            ?? (usesHardware ? { TrackpadEventTap.start(handler: $0, events: TrackpadMotionHandler.events, name: "MacPocket trackpad motion tap") } : nil)
        self.defaults = defaults
        self.secondsSinceLeftClick = secondsSinceLeftClick
        self.frontmostApplication = frontmostApplication
        self.stream = stream
        self.executor = executor ?? SystemInputActions.trackpad
        self.usesHardware = usesHardware
        settings = TrackpadGestureSettings.load(from: defaults)
        pause = TrackpadGesturePause.load(from: defaults, now: now())
        performer.service = self
        // Follows Settings › Import and Reset, so the next change does not save the older copy over them.
        settingsObserver = DefaultsKeyObserver.shared.follow([TrackpadGestureSettings.storageKey], in: defaults, into: self, \.settings,
                                                             load: TrackpadGestureSettings.load(from:))
    }

    var isAvailable: Bool { stream.isAvailable }

    func start() {
        guard !moduleRunning else { return }
        moduleRunning = true
        activationObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.clickTapFailed = false
                self?.motionTapFailed = false
                self?.refreshEnvironment()
            }
        }
        refreshEnvironment()
        reconfigure()
        schedulePauseEnd()
    }

    func stopForModule() {
        moduleRunning = false
        trialMode = false
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
        activationObserver = nil
        reconfigure()
        schedulePauseEnd()
    }

    func refreshEnvironment() {
        endPauseIfDue()
        let nowTrusted = AccessibilityTrustMonitor.shared.isTrusted()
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
        let available = gesturesLive && stream.isAvailable
        let wanted = available ? settings.arbiterConfiguration() : nil
        if wanted != activeConfiguration {
            activeConfiguration = wanted
            if let wanted { relay.configure(wanted) { [weak self] event in self?.handle(event) } } else { relay.stop() }
        }
        let needsStream = wanted != nil || (available && settings.convertsClicks(systemThreeFingerDrag: systemThreeFingerDrag))
        if needsStream, !listening {
            stream.subscribe(self, sink: { [relay, fingers] device, contacts, timestamp in
                                 let claim = relay.process(device: device, contacts: contacts, timestamp: timestamp)
                                 fingers.record(device: device, contacts: contacts, claim: claim)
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
        configureTaps()
    }

    // MARK: - Pause

    /// Gestures can act: the module runs and nothing pauses them.
    private var gesturesLive: Bool { moduleRunning && pause == nil }

    /// Holds every gesture back and unsubscribes at once. Saved, so a relaunch keeps the pause until its end.
    func pause(for duration: TrackpadGesturePauseDuration) {
        setPause(.starting(duration, at: now()))
    }

    func resume() { setPause(nil) }

    private func setPause(_ newValue: TrackpadGesturePause?) {
        TrackpadGesturePause.save(newValue, to: defaults)
        guard newValue != pause else { return }
        pause = newValue
        // Nothing is recognized while paused, so a trial would show nothing; it ends with the pause.
        if newValue != nil { trialMode = false }
        reconfigure()
        schedulePauseEnd()
    }

    /// Resumes when the pause's end has passed (also a pause whose stored end a clock change made unbelievable).
    private func endPauseIfDue() {
        if let pause, !pause.isActive(at: now()) { resume() }
    }

    /// One timer at the end of a timed pause while the module runs, and a wake observer beside it; nothing for a
    /// pause until resumed or no pause. Each call replaces what the previous one scheduled.
    private func schedulePauseEnd() {
        pauseTimer?.invalidate()
        pauseTimer = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
        guard moduleRunning, let end = pause?.end else { return }
        let timer = Timer(fire: end, interval: 0, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.pauseTimerFired() } }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        pauseTimer = timer
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.endPauseIfDue() }
        }
    }

    /// Ends the pause, or schedules again when the wall clock went back since the timer was set: the pause must
    /// never be left without its timer.
    private func pauseTimerFired() {
        endPauseIfDue()
        if pause != nil { schedulePauseEnd() }
    }

    /// The system's four-finger swipe between Spaces is on in some trackpad domain.
    var systemSpacesSwipeIsOn: Bool {
        systemPreferences().contains { ($0[TrackpadSystemGestures.fourFingerHorizontalSwipeKey] as? Int) == 2 }
    }

    #if DEBUG
    /// When the pause timer fires; nil without one.
    var pauseTimerFireDate: Date? { pauseTimer?.isValid == true ? pauseTimer?.fireDate : nil }
    /// What the pause timer does when it fires, without waiting for it.
    func diagnosticPauseTimerFired() { pauseTimerFired() }
    #endif

    private func restartRecognizer() {
        fingers.reset()
        guard let activeConfiguration else { return }
        relay.configure(activeConfiguration) { [weak self] event in self?.handle(event) }
    }

    // MARK: - Event taps

    /// Creates or removes both taps, the permission timer and the frontmost-app observer they share, and publishes
    /// what the taps read.
    private func configureTaps() {
        let clickWanted = gesturesLive && settings.convertsClicks(systemThreeFingerDrag: systemThreeFingerDrag) && startClickTap != nil && stream.isAvailable
        let motionWanted = gesturesLive && !settings.blockedSystemMotions.isEmpty && startMotionTap != nil && stream.isAvailable
        let wanted = clickWanted || motionWanted
        if wanted, permissionWatch == nil {
            permissionWatch = AccessibilityTrustMonitor.shared.watch { [weak self] in self?.refreshTrust() }
        } else if !wanted {
            permissionWatch = nil
        }
        publishSnapshots()
        let permitted = trusted || !usesHardware
        configureClickTap(active: clickWanted && permitted)
        if !clickWanted, clickTapFailed { clickTapFailed = false }
        configureMotionTap(active: motionWanted && permitted)
        if !motionWanted, motionTapFailed { motionTapFailed = false }
        observeFrontmost(clickTap != nil || motionTap != nil)
    }

    /// A tap holding a converted press stays until that press is released (`clickReleased`), so a middle-button
    /// down never goes without its up.
    private func configureClickTap(active: Bool) {
        if active, clickTap == nil, !clickTapFailed, let startClickTap {
            if let created = startClickTap(clickHandler) { clickTap = created } else { clickTapFailed = true }
        } else if !active, let clickTap, clickHandler.isIdle {
            clickTap.stop()
            clickHandler.attach(nil)
            self.clickTap = nil
        }
    }

    private func configureMotionTap(active: Bool) {
        if active, motionTap == nil, !motionTapFailed, let startMotionTap {
            if let created = startMotionTap(motionHandler) { motionTap = created } else { motionTapFailed = true }
        } else if !active, let motionTap {
            motionTap.stop()
            motionHandler.attach(nil)
            self.motionTap = nil
        }
    }

    /// Reads Accessibility once, for a status shown outside the page; no timer.
    func refreshTrust() {
        let nowTrusted = AccessibilityTrustMonitor.shared.isTrusted()
        guard nowTrusted != trusted else { return }
        trusted = nowTrusted
        clickTapFailed = false
        motionTapFailed = false
        configureTaps()
    }

    private func publishSnapshots() {
        let application = frontmostApplication(), accepting = gesturesLive && (trusted || !usesHardware) && !trialMode
        clickHandler.publish(.init(settings: settings, systemThreeFingerDrag: systemThreeFingerDrag, application: application,
                                   availableActions: availableActions(for: [.threeFingerClick]), accepting: accepting))
        motionHandler.publish(.init(settings: settings, application: application,
                                    availableActions: availableActions(for: TrackpadSystemMotion.allCases.flatMap(\.slots)), accepting: accepting))
        motionHandler.armTip(settings.blockedSystemMotions.contains(.spacesSwipe) && TrackpadFullScreenTip.isAvailable(in: defaults))
    }

    // MARK: - Full-screen tip

    /// The motion tap dropped a Spaces swipe: in a full-screen app, say once in a while (at most three times in
    /// all) how to leave it. The window is read only here, after the throttled hop, never on the tap's thread.
    fileprivate func offerFullScreenTip() {
        guard !tipCheckRunning, gesturesLive, !trialMode, TrackpadFullScreenTip.isAvailable(in: defaults) else { return }
        tipCheckRunning = true
        Task { [weak self] in
            guard let self else { return }
            let fullScreen = await self.frontmostIsFullScreen()
            self.tipCheckRunning = false
            guard fullScreen == true, self.gesturesLive, TrackpadFullScreenTip.isAvailable(in: self.defaults) else { return }
            self.showTip(String(localized: "Masaüstünü değiştirmek için ⌘ basılı tutarak kaydır"))
            TrackpadFullScreenTip.recordShown(in: self.defaults)
            self.publishSnapshots()
        }
    }

    nonisolated private static func readFrontmostIsFullScreen() async -> Bool? {
        guard let application = await MainActor.run(body: { NSWorkspace.shared.frontmostApplication.map(SwitcherForegroundApplication.init) }) else {
            return nil
        }
        return await SwitcherForegroundWindowReader.shared.isFullscreen(application)
    }

    /// The actions assigned to `slots` anywhere that can run now.
    private func availableActions(for slots: [TrackpadGesture]) -> Set<MouseButtonAction> {
        let bindings = ([settings.bindings] + Array(settings.profiles.values)).flatMap { map in slots.compactMap { map[$0.rawValue] } }
        return Set(bindings.map(\.action).filter { $0 != .native && executor.isAvailable($0) })
    }

    private func observeFrontmost(_ observe: Bool) {
        guard observe != (frontmostObserver != nil) else { return }
        if let frontmostObserver { NSWorkspace.shared.notificationCenter.removeObserver(frontmostObserver) }
        frontmostObserver = nil
        guard observe else { return }
        frontmostObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.publishSnapshots() }
        }
    }

    /// A converted press runs its action here, on the main actor, if the click is still wanted.
    fileprivate func performClick(_ binding: MouseButtonBinding) {
        guard gesturesLive, settings.enabled, !trialMode, executor.isAvailable(binding.action) else { return }
        executor.perform(binding)
    }

    /// The tap released its last converted press: remove it now if it is no longer wanted.
    fileprivate func clickReleased() { configureTaps() }

    /// Posting a click or keys needs Accessibility; without it the gesture does nothing rather than half-working.
    /// The frontmost app is read here, when the gesture fires, so its profile or exclusion applies.
    func handle(_ event: TrackpadGestureEvent) {
        guard gesturesLive, settings.enabled else { return }
        // Pressing the trackpad down with three fingers is a click, not a tap: it already clicked, so a second
        // (synthetic) action would act twice, e.g. open a link in this tab and in a new one.
        // The click tap's own record covers a press it converted or swallowed, whatever the system state reports.
        let window = TrackpadGestureArbiter.maximumTapDuration + Self.clickLatency
        if case .tap = event, secondsSinceLeftClick() <= window || clickHandler.secondsSinceConversion <= window { return }
        let application = frontmostApplication()
        let command = settings.command(for: event, application: application)
        let permitted = !usesHardware || (AccessibilityTrustMonitor.shared.isTrusted() && !IsSecureEventInputEnabled())
        let available = command.map { executor.isAvailable($0.binding.action) } ?? false
        // Decided here, so the trial panel shows what happened to this gesture, not what would happen now.
        let run: TrackpadRecognizedGesture.Run = command == nil ? .nothing : trialMode ? .heldForTrial : !permitted ? .notPermitted
            : !available ? .actionOff : .ran
        gestureObserver?(TrackpadRecognizedGesture(preview: settings.preview(for: event, application: application), application: application, run: run))
        guard run == .ran, let command else { return }
        // Rotation steps arrive as one event; the performer counts identical waiting requests into one.
        for _ in 0..<command.repeats { executor.perform(command.binding) }
        // The trackpad plays haptics only under a finger: a tap arrives after the fingers lifted, so it gets none.
        guard settings.hapticFeedback else { return }
        if case .tap = event { return }
        gestureFeedback()
    }

    #if DEBUG
    func diagnosticProcess(device: UInt64, contacts: [SwitcherGestureContact]?, timestamp: Double) {
        relay.process(device: device, contacts: contacts, timestamp: timestamp)
    }
    /// Feeds a constructed (never posted) event through the click tap's handler, as the tap thread would.
    func diagnosticClick(_ type: CGEventType, _ event: CGEvent) -> CGEvent? { clickHandler.handle(type, event) }
    /// What the main actor does when the motion tap offers the full-screen tip, without a real swipe.
    func diagnosticOfferFullScreenTip() { offerFullScreenTip() }
    /// Feeds a constructed (never posted) gesture event through the motion tap's handler; nil when it was dropped.
    func diagnosticMotion(_ type: CGEventType, _ event: CGEvent) -> CGEvent? { motionHandler.handle(type, event) }
    var moduleDiagnosticResources: [String: Int] {
        ["observer": activationObserver == nil ? 0 : 1, "listening": listening ? 1 : 0, "recognizer": activeConfiguration == nil ? 0 : 1,
         "clickTap": clickTap == nil ? 0 : 1, "clickHeld": clickHandler.isIdle ? 0 : 1, "permissionTimer": permissionWatch == nil ? 0 : 1,
         "frontmostObserver": frontmostObserver == nil ? 0 : 1, "motionTap": motionTap == nil ? 0 : 1,
         "pauseTimer": pauseTimer?.isValid == true ? 1 : 0, "wakeObserver": wakeObserver == nil ? 0 : 1]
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

    func offerTip() {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.service?.offerFullScreenTip() } }
    }
}
