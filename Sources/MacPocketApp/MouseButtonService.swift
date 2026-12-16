import AppKit
import ApplicationServices
import Carbon
import Combine
import MacPocketCore

/// A weak resolver lets scrolling yield a mapped side wheel without instantiating a disabled module.
@MainActor enum MouseInputClaims {
    private static var owner: ObjectIdentifier?
    private static var resolver: ((CGEvent) -> Bool)?
    static func install(owner: AnyObject, resolver: @escaping (CGEvent) -> Bool) {
        self.owner = ObjectIdentifier(owner)
        self.resolver = resolver
    }
    static func remove(owner: AnyObject) {
        if self.owner == ObjectIdentifier(owner) { self.owner = nil; resolver = nil }
    }
    static func claims(_ event: CGEvent) -> Bool { resolver?(event) == true }
}

@MainActor
final class MouseButtonService: ObservableObject {
    static let shared = MouseButtonService()
    #if DEBUG
    private let moduleProbe = ModuleServiceProbe("MouseButtonService")
    #endif
    @Published var settings: MouseButtonSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save(to: defaults)
            generation &+= 1
            configureTap(resetFailure: true)
        }
    }
    @Published private(set) var trusted = AXIsProcessTrusted()
    @Published private(set) var tapActive = false
    @Published private(set) var failure: String?
    @Published private(set) var capturing = false
    @Published private(set) var detected: MouseButtonInput?
    var recordingShortcut = false { didSet { generation &+= 1 } }
    private(set) var moduleRunning = false
    private let defaults: UserDefaults
    private let usesHardware: Bool
    private let executor: any InputActionPerforming
    /// A monotonic clock in seconds, read as each wheel tick is handled.
    private let now: () -> TimeInterval
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var observers: [NSObjectProtocol] = []
    private var permissionWatch: AnyCancellable?
    private var captureMonitor: Any?
    private var captureTimer: Timer?
    private var router = MouseButtonRouter()
    private var generation: UInt64 = 0
    private var sessionActive = true
    private var sleeping = false
    private var creationFailed = false
    nonisolated static let marker = SystemInputActions.marker

    init(defaults: UserDefaults = .standard, usesHardware: Bool = true, executor: (any InputActionPerforming)? = nil,
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.defaults = defaults
        self.usesHardware = usesHardware
        self.executor = executor ?? SystemInputActions.shared
        self.now = now
        settings = MouseButtonSettings.load(from: defaults)
    }
    func start() {
        guard !moduleRunning else { return }
        moduleRunning = true
        sessionActive = true
        sleeping = false
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification,
                     NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.contextChanged(name) }
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.configureTap(resetFailure: true) }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopCapture() }
        })
        configureTap(resetFailure: true)
    }
    func stopForModule() {
        moduleRunning = false
        generation &+= 1
        recordingShortcut = false
        stopCapture()
        configureTap()
        for observer in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            NotificationCenter.default.removeObserver(observer)
        }
        observers = []
        router.reset()
        failure = nil
    }
    func refreshPermission() { configureTap(resetFailure: true) }

    private func contextChanged(_ name: Notification.Name) {
        switch name {
        case NSWorkspace.sessionDidResignActiveNotification: sessionActive = false
        case NSWorkspace.sessionDidBecomeActiveNotification: sessionActive = true
        case NSWorkspace.willSleepNotification: sleeping = true
        case NSWorkspace.didWakeNotification: sleeping = false
        default: return
        }
        if !sessionActive || sleeping { generation &+= 1; stopCapture() }
        configureTap(resetFailure: true)
    }

    private func configureTap(resetFailure: Bool = false) {
        // Runs every second while enabled: publish only real changes, or every open view redraws each tick.
        let nowTrusted = AccessibilityTrustMonitor.shared.isTrusted()
        let trustChanged = nowTrusted != trusted
        if trustChanged { trusted = nowTrusted }
        if resetFailure || trustChanged {
            creationFailed = false
            if failure != nil { failure = nil }
        }
        let enabled = moduleRunning && settings.enabled && sessionActive && !sleeping
        let wanted = enabled && trusted && !IsSecureEventInputEnabled() && usesHardware
        if wanted, tap == nil, !creationFailed {
            let callback: CGEventTapCallBack = { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let owner = Unmanaged<MouseButtonService>.fromOpaque(context).takeUnretainedValue()
                let keep = MainActor.assumeIsolated { owner.handle(type, event) }
                return keep ? Unmanaged.passUnretained(event) : nil
            }
            let types: [CGEventType] = [.otherMouseDown, .otherMouseUp, .otherMouseDragged, .scrollWheel]
            let mask = types.reduce(CGEventMask(0)) {
                $0 | CGEventMask(1 << $1.rawValue)
            }
            if let created = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                               eventsOfInterest: mask, callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()),
               let source = CFMachPortCreateRunLoopSource(nil, created, 0) {
                tap = created
                self.source = source
                CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
                CGEvent.tapEnable(tap: created, enable: true)
                MouseInputClaims.install(owner: self) { [weak self] event in self?.claimedWheel(event) == true }
            } else {
                creationFailed = true
                failure = String(localized: "Fare olayları alınamadı. Erişilebilirlik iznini kontrol edip yeniden dene.")
            }
        } else if !wanted {
            let removed = tap != nil
            if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
            if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
            tap = nil
            source = nil
            if removed || !enabled || usesHardware { router.reset() }
            MouseInputClaims.remove(owner: self)
        }
        if tapActive != (tap != nil) { tapActive = tap != nil }
        if enabled && permissionWatch == nil {
            permissionWatch = AccessibilityTrustMonitor.shared.watch { [weak self] in self?.configureTap() }
        } else if !enabled { permissionWatch = nil }
    }

    static func wheelInput(_ event: CGEvent) -> MouseButtonInput? {
        let points = (event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1), event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2))
        let fixed = (event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1), event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2))
        let lines = (Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis1)), Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis2)))
        let delta = points.0 != 0 || points.1 != 0 ? points : (fixed.0 != 0 || fixed.1 != 0 ? fixed : lines)
        return .wheel(vertical: delta.0, horizontal: delta.1, continuous: event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0)
    }
    private var acceptsInput: Bool {
        moduleRunning && settings.enabled && sessionActive && !sleeping && !recordingShortcut && !capturing && (!usesHardware || (trusted && !IsSecureEventInputEnabled()))
    }
    private func resolved(_ input: MouseButtonInput) -> MouseButtonBinding? {
        guard acceptsInput else { return nil }
        let binding = settings.binding(for: input, application: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        guard binding.isExecutable(on: input), actionAvailable(binding.action) else { return nil }
        return binding
    }
    func actionAvailable(_ action: MouseButtonAction) -> Bool { executor.isAvailable(action) }
    private func claimedWheel(_ event: CGEvent) -> Bool {
        !isSynthetic(event) && Self.wheelInput(event).flatMap(resolved) != nil
    }
    private func isSynthetic(_ event: CGEvent) -> Bool {
        let value = event.getIntegerValueField(.eventSourceUserData)
        return value == Self.marker || value == MouseScrollService.marker
    }
    /// No AX queries, panel creation, key posting, or other potentially slow work runs inside the event tap.
    @discardableResult func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            router.reset()
            generation &+= 1
            // Always turn it back on: a tap left off while capturing or recording a shortcut stays off for good,
            // because the timer only creates a tap when there is none. `acceptsInput` already gates the actions.
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return true
        }
        // Marked events are MacPocket's own: posted actions, and the Trackpad's three-finger click rewritten to the
        // middle button (`TrackpadClickHandler`). Acting on them would run a mapped middle button for a trackpad click.
        guard !isSynthetic(event) else { return true }
        let decision: MouseButtonRouter.Decision
        if type == .scrollWheel {
            guard let input = Self.wheelInput(event) else { return true }
            // Timed when handled, not from `event.timestamp`, whose unit cannot be relied on.
            decision = router.wheel(input, at: now(), proposed: resolved(input))
        } else {
            let phase: MouseButtonRouter.Phase
            switch type { case .otherMouseDown: phase = .down; case .otherMouseUp: phase = .up; case .otherMouseDragged: phase = .drag; default: return true }
            let button = Int(event.getIntegerValueField(.mouseEventButtonNumber))
            decision = router.button(button, phase: phase, proposed: MouseButtonInput(rawValue: button).flatMap(resolved))
        }
        switch decision {
        case .pass: return true
        case .consume: return false
        case .perform(let binding):
            let app = NSWorkspace.shared.frontmostApplication
            let pid = app?.processIdentifier, launch = app?.launchDate
            let expectedGeneration = generation
            DispatchQueue.main.async { [weak self] in
                guard let self, expectedGeneration == self.generation, self.acceptsInput, self.actionAvailable(binding.action),
                      let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier == pid, front.launchDate == launch else { return }
                self.executor.perform(binding)
            }
            return false
        }
    }
    func beginCapture() {
        stopCapture()
        guard moduleRunning else { return }
        capturing = true
        detected = nil
        generation &+= 1
        captureMonitor = NSEvent.addLocalMonitorForEvents(matching: [.otherMouseDown, .scrollWheel]) { [weak self] event in
            guard let self else { return event }
            let consumed: Bool = MainActor.assumeIsolated {
                let input = event.type == .otherMouseDown ? MouseButtonInput(rawValue: event.buttonNumber) : event.cgEvent.flatMap(Self.wheelInput)
                guard let input else { return false }
                self.detected = input
                self.stopCapture()
                return true
            }
            return consumed ? nil : event
        }
        let timer = Timer(timeInterval: 10, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.stopCapture() } }
        RunLoop.main.add(timer, forMode: .common)
        captureTimer = timer
    }
    func stopCapture() {
        if let captureMonitor { NSEvent.removeMonitor(captureMonitor) }
        captureMonitor = nil
        captureTimer?.invalidate()
        captureTimer = nil
        capturing = false
    }
    func clearDetected(_ input: MouseButtonInput) { if detected == input { detected = nil } }
    #if DEBUG
    func diagnosticContextChanged(_ name: Notification.Name) { contextChanged(name) }
    func diagnosticInstallClaims() {
        guard !usesHardware else { return }
        MouseInputClaims.install(owner: self) { [weak self] event in self?.claimedWheel(event) == true }
    }
    var moduleDiagnosticResources: [String: Int] {
        ["observers": observers.count, "tap": tap == nil ? 0 : 1, "source": source == nil ? 0 : 1,
         "timer": permissionWatch == nil ? 0 : 1, "capture": captureMonitor == nil ? 0 : 1,
         "captureTimer": captureTimer?.isValid == true ? 1 : 0, "pressed": router.pressed.count]
    }
    #endif
}
