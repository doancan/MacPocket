import AppKit
import Combine
import MacPocketCore

/// The double-click filter's decisions, on the tap's own thread: every click of the Mac waits for it, so it reads
/// only the settings the main actor publishes and the sender table, nothing slow.
final class MouseClickFilterHandler: TrackpadTapHandling, @unchecked Sendable {
    // Safe to share: `settings`, `filter` and `tap` are only touched under `lock`; the closures are Sendable.
    static let events = TrackpadEventTap.mask([CGEventType.leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp,
                                               .rightMouseDragged, .otherMouseDown, .otherMouseUp, .otherMouseDragged].map(\.rawValue))

    private let lock = NSLock()
    private var settings = MouseClickFilterSettings()
    private var filter = MouseClickFilter()
    private var tap: CFMachPort?
    private let origin: @Sendable (CGEvent) -> PointerEventOrigin
    private let now: @Sendable () -> TimeInterval
    private let filtered: @Sendable (Int) -> Void

    /// `now` is a monotonic clock in seconds; `filtered` gets the handler's count after each dropped press. Both are
    /// called on the tap thread.
    init(origin: @escaping @Sendable (CGEvent) -> PointerEventOrigin = { PointerSenderDirectory.shared.origin(of: $0) },
         now: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         filtered: @escaping @Sendable (Int) -> Void) {
        self.origin = origin
        self.now = now
        self.filtered = filtered
    }

    func publish(_ settings: MouseClickFilterSettings) {
        lock.lock()
        self.settings = settings
        lock.unlock()
    }

    func attach(_ tap: CFMachPort?) {
        lock.lock()
        self.tap = tap
        filter.reset()
        lock.unlock()
    }

    /// Events went by unseen while the tap was off, a dropped press's release among them perhaps: start clean.
    func reenable() {
        lock.lock()
        filter.reset()
        let tap = self.tap
        lock.unlock()
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    func handle(_ type: CGEventType, _ event: CGEvent, proxy: CGEventTapProxy?) -> CGEvent? {
        guard let phase = Self.phase(type), !Self.isMacPocketInput(event), origin(event) == .mouse else { return event }
        let button = Int(event.getIntegerValueField(.mouseEventButtonNumber))
        // Read when the event is handled, not from `event.timestamp`, whose unit cannot be relied on. This
        // tap sits at the HID level, so the event is handled as it arrives.
        let time = now()
        lock.lock()
        let decision = filter.decide(button: button, phase: phase, at: time, clickState: event.getIntegerValueField(.mouseEventClickState),
                                     settings: settings)
        let count = filter.filteredCount
        lock.unlock()
        switch decision {
        case .pass(let clickState):
            if let clickState { event.setIntegerValueField(.mouseEventClickState, value: clickState) }
            return event
        case .drop:
            if phase == .down { filtered(count) }
            return nil
        case .passAsMove:
            event.type = .mouseMoved
            return event
        }
    }

    static func phase(_ type: CGEventType) -> MouseClickFilter.Phase? {
        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown: .down
        case .leftMouseUp, .rightMouseUp, .otherMouseUp: .up
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged: .drag
        default: nil
        }
    }

    /// Clicks MacPocket posts itself (button actions, a trackpad click turned into a middle click).
    private static func isMacPocketInput(_ event: CGEvent) -> Bool {
        let marker = event.getIntegerValueField(.eventSourceUserData)
        return marker == MouseButtonService.marker || marker == MouseScrollService.marker
    }
}

/// The double-click filter of the Fare Tuşları module (Fare › Tuşlar). Off by default; while on, a tap at the HID
/// level, ahead of every session tap, drops a worn button's bounce before button actions or apps see it (ADR 0023).
@MainActor final class MouseClickFilterService: ObservableObject {
    static let shared = MouseClickFilterService()
    #if DEBUG
    private let moduleProbe = ModuleServiceProbe("MouseClickFilterService")
    #endif

    @Published var settings: MouseClickFilterSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save(to: defaults)
            handler.publish(settings)
            configureTap(resetFailure: true)
        }
    }
    /// Presses dropped since MacPocket started.
    @Published private(set) var filteredThisSession = 0
    @Published private(set) var trusted: Bool
    @Published private(set) var failure: String?
    @Published private(set) var tapActive = false
    private(set) var moduleRunning = false

    private let defaults: UserDefaults
    private let isTrusted: @MainActor () -> Bool
    private let tapStarter: (MouseClickFilterHandler) -> (any TrackpadEventTapping)?
    private let senders: PointerSenderDirectory
    private let handler: MouseClickFilterHandler
    private var tap: (any TrackpadEventTapping)?
    private var creationFailed = false
    private var activationObserver: NSObjectProtocol?
    private var permissionWatch: AnyCancellable?
    private var settingsObserver: AnyCancellable?

    init(defaults: UserDefaults = .standard, isTrusted: @escaping @MainActor () -> Bool = { AccessibilityTrustMonitor.shared.isTrusted() },
         senders: PointerSenderDirectory = .shared,
         tapStarter: ((MouseClickFilterHandler) -> (any TrackpadEventTapping)?)? = nil) {
        self.defaults = defaults
        self.isTrusted = isTrusted
        self.senders = senders
        self.tapStarter = tapStarter ?? { TrackpadEventTap.start(handler: $0, events: MouseClickFilterHandler.events,
                                                                 name: "MacPocket.mouseClickFilter", location: .cghidEventTap) }
        trusted = isTrusted()
        settings = MouseClickFilterSettings.load(from: defaults)
        let counter = FilteredCounter()
        handler = MouseClickFilterHandler(origin: { [senders] in senders.origin(of: $0) }) { _ in counter.record() }
        counter.owner = self
        handler.publish(settings)
        // Follows Settings › Import and Reset, so the next change does not save the older copy over them.
        settingsObserver = DefaultsKeyObserver.shared.follow([MouseClickFilterSettings.storageKey], in: defaults, into: self, \.settings,
                                                             load: MouseClickFilterSettings.load(from:))
    }

    /// Whether the device behind a click can be read here; without it the filter cannot keep away from trackpads.
    var readsOrigin: Bool { senders.readsOrigin }

    func start() {
        guard !moduleRunning else { return }
        moduleRunning = true
        PointerSenderTracking.retain(self)
        activationObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.configureTap(resetFailure: true) }
        }
        configureTap(resetFailure: true)
    }

    func stopForModule() {
        guard moduleRunning else { return }
        moduleRunning = false
        configureTap()
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
        activationObserver = nil
        PointerSenderTracking.release(self)
        failure = nil
    }

    func retry() { configureTap(resetFailure: true) }

    func configureTap(resetFailure: Bool = false) {
        let nowTrusted = isTrusted()
        if resetFailure || nowTrusted != trusted {
            creationFailed = false
            if failure != nil { failure = nil }
        }
        if trusted != nowTrusted { trusted = nowTrusted }
        let enabled = moduleRunning && settings.enabled
        let wanted = enabled && nowTrusted && readsOrigin
        if wanted, tap == nil, !creationFailed {
            tap = tapStarter(handler)
            if tap == nil {
                creationFailed = true
                failure = String(localized: "Fare olayları alınamadı. Erişilebilirlik iznini kontrol edip yeniden dene.")
            }
        } else if !wanted, let running = tap {
            running.stop()
            handler.attach(nil)
            tap = nil
        }
        if tapActive != (tap != nil) { tapActive = tap != nil }
        if enabled, permissionWatch == nil {
            permissionWatch = AccessibilityTrustMonitor.shared.watch { [weak self] in self?.configureTap() }
        } else if !enabled {
            permissionWatch = nil
        }
    }

    /// Hops a dropped press from the tap thread to the page's count.
    private final class FilteredCounter: Sendable {
        @MainActor weak var owner: MouseClickFilterService?
        func record() {
            DispatchQueue.main.async { MainActor.assumeIsolated { self.owner?.filteredThisSession += 1 } }
        }
    }
}

#if DEBUG
extension MouseClickFilterService {
    var moduleDiagnosticResources: [String: Int] {
        ["tap": tap == nil ? 0 : 1, "observer": activationObserver == nil ? 0 : 1, "permissionTimer": permissionWatch == nil ? 0 : 1]
    }
}
#endif
