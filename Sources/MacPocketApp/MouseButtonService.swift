import AppKit
import ApplicationServices
import Carbon
import Combine
import MacPocketCore

/// Lets scrolling yield a side wheel the mouse buttons have a binding for, without instantiating a disabled module.
/// Asked on the scroll tap's thread, so it answers from the button tap's snapshot.
enum MouseInputClaims {
    private final class Slot: @unchecked Sendable {
        // Safe to share: `handler` is only touched under `lock`.
        let lock = NSLock()
        var handler: MouseButtonTapHandler?
    }
    private static let slot = Slot()
    static func install(_ handler: MouseButtonTapHandler) { slot.lock.withLock { slot.handler = handler } }
    static func remove(_ handler: MouseButtonTapHandler) {
        slot.lock.withLock { if slot.handler === handler { slot.handler = nil } }
    }
    static func claims(_ event: CGEvent) -> Bool { slot.lock.withLock { slot.handler }?.claims(event) == true }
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
    @Published private(set) var capturing = false {
        didSet { if capturing != oldValue { publishSnapshot() } }
    }
    @Published private(set) var detected: MouseButtonInput?
    var recordingShortcut = false { didSet { generation &+= 1; publishSnapshot() } }
    private(set) var moduleRunning = false
    private let defaults: UserDefaults
    private var settingsObserver: AnyCancellable?
    private let usesHardware: Bool
    /// Whether a password field holds the keyboard; the bindings stop then.
    private let secureInput: @MainActor () -> Bool
    private let executor: any InputActionPerforming
    private var eventTap: (any TrackpadEventTapping)?
    private let handler: MouseButtonTapHandler
    /// The Logitech devices whose extra buttons macOS never reports.
    let logitech: LogitechDeviceService
    /// Whether the Tuşlar tab is on screen: it lists the connected Logitech devices even before anything is assigned.
    var pageVisible = false { didSet { if pageVisible != oldValue { publishSnapshot() } } }
    /// Starts the tap on its own thread; nil when macOS refuses it. Replaced in tests, which never touch real input.
    private let tapStarter: (MouseButtonTapHandler) -> (any TrackpadEventTapping)?
    private var observers: [NSObjectProtocol] = []
    /// Follows the modules and settings an action needs, so the tap's list of available actions stays current.
    private var availabilityWatch: AnyCancellable?
    private var permissionWatch: AnyCancellable?
    private var captureMonitor: Any?
    private var captureTimer: Timer?
    /// Bumped whenever a pending action must no longer run; the tap stamps each request with it.
    private var generation: UInt64 = 0 { didSet { publishSnapshot() } }
    private var sessionActive = true
    private var sleeping = false
    private var creationFailed = false
    nonisolated static let marker = SystemInputActions.marker

    init(defaults: UserDefaults = .standard, usesHardware: Bool = true, executor: (any InputActionPerforming)? = nil,
         now: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         tapStarter: ((MouseButtonTapHandler) -> (any TrackpadEventTapping)?)? = nil,
         logitechHardware: (any LogitechHardware)? = nil, secureInput: (@MainActor () -> Bool)? = nil) {
        self.secureInput = secureInput ?? { usesHardware && IsSecureEventInputEnabled() }
        self.defaults = defaults
        self.usesHardware = usesHardware
        self.executor = executor ?? SystemInputActions.shared
        self.tapStarter = tapStarter ?? { TrackpadEventTap.start(handler: $0, events: MouseButtonTapHandler.events, name: "MacPocket.mouseButtons") }
        settings = MouseButtonSettings.load(from: defaults)
        let box = WeakBox()
        handler = MouseButtonTapHandler(now: now, perform: { request in
            DispatchQueue.main.async { MainActor.assumeIsolated { box.service?.run(request) } }
        }, tapWasReset: {
            // Releases went by unseen while the tap was off: pending actions must not run.
            DispatchQueue.main.async { MainActor.assumeIsolated { box.service?.generation &+= 1 } }
        }, detected: { input in
            DispatchQueue.main.async { MainActor.assumeIsolated { box.service?.captured(input) } }
        })
        logitech = LogitechDeviceService(hardware: logitechHardware ?? (usesHardware ? SystemLogitechHardware() : nil),
                                         recordFile: usesHardware ? PocketIdentity.supportDirectory.appending(path: "LogitechDiverts.json") : nil,
                                         event: { [handler] in handler.handle($0) })
        box.service = self
        publishSnapshot()
        // Follows Settings › Import and Reset, so the next change does not save the older copy over them.
        settingsObserver = DefaultsKeyObserver.shared.follow([MouseButtonSettings.storageKey], in: defaults, into: self, \.settings,
                                                             load: MouseButtonSettings.load(from:))
    }

    /// The handler's way back to the service without keeping it alive.
    @MainActor private final class WeakBox {
        // Written once on the main actor before the handler can call, then only read on the main actor.
        weak var service: MouseButtonService?
    }

    /// Copies what the tap needs to decide; called whenever any of it changes.
    private func publishSnapshot() {
        let app = NSWorkspace.shared.frontmostApplication
        let actions = Set(([settings.bindings] + Array(settings.profiles.values)).flatMap(\.values).map(\.action))
            .filter { $0 != .native && executor.isAvailable($0) }
        let snapshot = MouseButtonTapHandler.Snapshot(
            settings: settings, frontmost: app?.bundleIdentifier, frontmostPID: app?.processIdentifier, frontmostLaunch: app?.launchDate,
            accepting: acceptsInputIgnoringSecureInput, honoursSecureInput: usesHardware, availableActions: actions, capturing: capturing,
            naturalScrolling: SystemScrollDirection.isNatural(in: defaults), generation: generation)
        handler.publish(snapshot)
        let awake = moduleRunning && sessionActive && !sleeping
        logitech.update(active: awake && (pageVisible || capturing || (settings.enabled && settings.usesLogitechControls)),
                        request: MouseButtonTapHandler.logitechRequest(for: snapshot, secureInput: secureInput()))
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
            MainActor.assumeIsolated {
                self?.configureTap(resetFailure: true)
                self?.logitech.refresh()
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopCapture() }
        })
        observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.publishSnapshot() }
        })
        availabilityWatch = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: defaults)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.publishSnapshot() } }
        configureTap(resetFailure: true)
    }
    /// `quitting` waits for the Logitech devices to get their buttons back; otherwise that finishes on its own.
    func stopForModule(quitting: Bool = false) {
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
        availabilityWatch = nil
        handler.resetRouter()
        failure = nil
        publishSnapshot()
        if quitting { logitech.waitUntilStopped() }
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
        let wanted = enabled && trusted && !secureInput() && usesHardware
        if wanted, eventTap == nil, !creationFailed {
            if let started = tapStarter(handler) {
                eventTap = started
                MouseInputClaims.install(handler)
            } else {
                creationFailed = true
                failure = String(localized: "Fare olayları alınamadı. Erişilebilirlik iznini kontrol edip yeniden dene.")
            }
        } else if !wanted {
            let removed = eventTap != nil
            eventTap?.stop()
            eventTap = nil
            handler.attach(nil)
            if removed || !enabled || usesHardware { handler.resetRouter() }
            MouseInputClaims.remove(handler)
        }
        // Runs every second while enabled: the tap's copy follows module and permission changes within a second.
        publishSnapshot()
        if tapActive != (eventTap != nil) { tapActive = eventTap != nil }
        if enabled && permissionWatch == nil {
            permissionWatch = AccessibilityTrustMonitor.shared.watch { [weak self] in self?.configureTap() }
        } else if !enabled { permissionWatch = nil }
    }

    static func wheelInput(_ event: CGEvent) -> MouseButtonInput? { MouseButtonTapHandler.wheelInput(event) }

    /// Everything that lets the bindings act, except secure input, which the tap reads as each event arrives.
    private var acceptsInputIgnoringSecureInput: Bool {
        moduleRunning && settings.enabled && sessionActive && !sleeping && !recordingShortcut && !capturing && (!usesHardware || trusted)
    }
    private var acceptsInput: Bool { acceptsInputIgnoringSecureInput && !secureInput() }
    func actionAvailable(_ action: MouseButtonAction) -> Bool { executor.isAvailable(action) }

    /// The tap's request, on the main actor: it runs only if nothing changed since the tap decided.
    private func run(_ request: MouseButtonTapHandler.Request) {
        guard request.generation == generation, acceptsInput, actionAvailable(request.binding.action),
              let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier == request.frontmostPID,
              front.launchDate == request.frontmostLaunch else { return }
        executor.perform(request.binding)
    }

    /// Runs the tap's decision for one event on the calling thread, as the tap thread would; checks and tests use it.
    /// Returns false when the event is dropped.
    @discardableResult func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            handler.reenable()
            return true
        }
        publishSnapshot()
        return handler.handle(type, event, proxy: nil) != nil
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
                self.captured(input)
                return true
            }
            return consumed ? nil : event
        }
        let timer = Timer(timeInterval: 10, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.stopCapture() } }
        RunLoop.main.add(timer, forMode: .common)
        captureTimer = timer
    }
    private func captured(_ input: MouseButtonInput) {
        guard capturing else { return }
        detected = input
        stopCapture()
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
        publishSnapshot()
        MouseInputClaims.install(handler)
    }
    var moduleDiagnosticResources: [String: Int] {
        ["observers": observers.count, "tap": eventTap == nil ? 0 : 1, "availabilityWatch": availabilityWatch == nil ? 0 : 1,
         "timer": permissionWatch == nil ? 0 : 1, "capture": captureMonitor == nil ? 0 : 1,
         "captureTimer": captureTimer?.isValid == true ? 1 : 0, "pressed": handler.pressedCount,
         "logitech": logitech.isActive ? 1 : 0]
    }
    #endif
}
