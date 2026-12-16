import AppKit
import ApplicationServices
import Combine
import MacPocketCore

/// Scroll direction per device and mouse-wheel rewriting for the Fare Kaydırma ve İmleç module. The tap runs on a
/// thread of its own while a direction is chosen or the wheel settings are on (`MouseScrollTapHandler`); notched
/// wheel events are handled here on the main actor. Nothing it does outlives it, so stopping, quitting or a crash
/// leaves scrolling exactly as macOS has it (ADR 0023).
@MainActor
final class MouseScrollService: ObservableObject {
    static let shared = MouseScrollService()
    #if DEBUG
    private let moduleProbe = ModuleServiceProbe("MouseScrollService")
    #endif
    private(set) var moduleRunning = false

    @Published var settings: MouseScrollSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save(to: defaults)
            publishSnapshot()
            configureTap(resetFailure: true)
        }
    }
    @Published private(set) var tapActive = false
    /// macOS's own direction setting, followed while the module runs and the page is shown.
    @Published private(set) var systemNatural: Bool
    /// Set when macOS refused the event tap; cleared by a retry, a settings change or a permission change.
    @Published private(set) var failure: String?

    private var activationObserver: NSObjectProtocol?
    private var workspaceObserver: NSObjectProtocol?
    private var systemDirectionObserver: NSObjectProtocol?
    private var eventTap: (any TrackpadEventTapping)?
    private var installed = false
    private var handler: MouseScrollTapHandler?
    /// Follows Accessibility being granted or revoked while MacPocket is in the background.
    private var permissionWatch: AnyCancellable?
    /// Accessibility as the last check saw it; the direction card warns when a choice cannot apply without it.
    @Published private(set) var trusted: Bool
    private let defaults: UserDefaults
    private let isTrusted: @MainActor () -> Bool
    /// Installs the event tap; false when macOS refused it. Replaced in tests, which never touch real input.
    private let tapInstaller: ((MouseScrollService) -> Bool)?
    private var creationFailed = false
    private var scroller = SmoothScroller()
    private var frameTimer: Timer?
    nonisolated static let marker: Int64 = 0x4D50_5343
    private var glideTarget: pid_t?
    private let senders: PointerSenderDirectory
    /// The session event field behind `NSEvent.isDirectionInvertedFromDevice`: 1 when macOS turned the event
    /// around for natural scrolling. Undocumented; ADR 0023 says how it was found.
    nonisolated static let invertedFromDeviceField = CGEventField(rawValue: 137)
    private static let frameRate = 60.0

    init(defaults: UserDefaults = .standard, isTrusted: @escaping @MainActor () -> Bool = { AccessibilityTrustMonitor.shared.isTrusted() },
         tapInstaller: ((MouseScrollService) -> Bool)? = nil, senders: PointerSenderDirectory = .shared,
         systemNatural: @escaping @MainActor () -> Bool = { SystemScrollDirection.isNatural(in: .standard) }) {
        self.defaults = defaults
        self.isTrusted = isTrusted
        self.tapInstaller = tapInstaller
        self.senders = senders
        self.readSystemNatural = systemNatural
        trusted = isTrusted()
        let natural = systemNatural()
        self.systemNatural = natural
        settings = MouseScrollSettings.load(from: defaults, systemNatural: natural)
        let origin: @Sendable (CGEvent) -> PointerEventOrigin = { [senders] in senders.origin(of: $0) }
        handler = MouseScrollTapHandler(origin: origin) { [weak self] event in
            // A notched wheel waits for the main actor as it always did; trackpad scrolling never does.
            let lent = LentEvent(event)
            return DispatchQueue.main.sync { MainActor.assumeIsolated { self?.handleWheel(lent.event) ?? true } }
        }
        publishSnapshot()
    }

    /// An event the tap thread hands to the main actor while it waits for the answer.
    private final class LentEvent: @unchecked Sendable {
        // Safe to share: the tap thread blocks in `DispatchQueue.main.sync` until the main actor is done with it.
        let event: CGEvent
        init(_ event: CGEvent) { self.event = event }
    }

    private func publishSnapshot() {
        handler?.publish(.init(settings: settings, frontmost: NSWorkspace.shared.frontmostApplication?.bundleIdentifier))
    }

    private let readSystemNatural: @MainActor () -> Bool

    /// Whether the device behind a continuous scroll can be read here; without it only wheels change direction.
    var readsOrigin: Bool { senders.readsOrigin }

    /// Reads macOS's direction setting again; the page calls it when it appears.
    func refreshSystemDirection() {
        let natural = readSystemNatural()
        if systemNatural != natural { systemNatural = natural }
    }

    func stopForModule() {
        moduleRunning = false
        configureTap()
        if failure != nil { failure = nil }
        frameTimer?.invalidate()
        frameTimer = nil
        scroller = SmoothScroller()
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
        activationObserver = nil
        if let workspaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver) }
        workspaceObserver = nil
        if let systemDirectionObserver { DistributedNotificationCenter.default().removeObserver(systemDirectionObserver) }
        systemDirectionObserver = nil
        PointerSenderTracking.release(self)
        glideTarget = nil
    }

    func start() {
        guard !moduleRunning, PocketModule.mouseScroll.isAvailable(in: defaults) else { return }
        moduleRunning = true
        PointerSenderTracking.retain(self)
        refreshSystemDirection()
        configureTap(resetFailure: true)
        activationObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshSystemDirection()
                self?.configureTap(resetFailure: true)
            }
        }
        // Only for what the page shows: each event carries the direction macOS gave it, which is what the tap reads.
        systemDirectionObserver = DistributedNotificationCenter.default().addObserver(forName: SystemScrollDirection.changeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshSystemDirection() }
        }
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.stopGlide()
                self?.publishSnapshot()
            }
        }
        publishSnapshot()
    }

    /// Tries again after a refused event tap (the page's Yeniden Dene).
    func retry() { configureTap(resetFailure: true) }

    func configureTap(resetFailure: Bool = false) {
        let nowTrusted = isTrusted()
        if resetFailure || nowTrusted != trusted {
            creationFailed = false
            if failure != nil { failure = nil }
        }
        if trusted != nowTrusted { trusted = nowTrusted }
        let enabled = moduleRunning && (settings.enabled || settings.choosesDirection)
        let wanted = enabled && nowTrusted
        if wanted && !installed && !creationFailed {
            if (tapInstaller ?? { $0.installTap() })(self) {
                installed = true
            } else {
                creationFailed = true
                failure = String(localized: "Fare olayları alınamadı. Erişilebilirlik iznini kontrol edip yeniden dene.")
            }
        } else if !wanted, installed {
            eventTap?.stop()
            eventTap = nil
            handler?.attach(nil)
            installed = false
        }
        if !wanted { frameTimer?.invalidate(); frameTimer = nil; scroller = SmoothScroller() }
        if tapActive != installed { tapActive = installed }
        schedulePermissionCheck(enabled)
    }

    /// Starts the session event tap on its own thread; false when macOS refuses it.
    private func installTap() -> Bool {
        guard let handler else { return false }
        eventTap = TrackpadEventTap.start(handler: handler, events: MouseScrollTapHandler.events, name: "MacPocket.mouseScroll")
        return eventTap != nil
    }

    /// While the tool is on, follows every `AccessibilityTrustMonitor` check, so granting or revoking it in System Settings takes
    /// effect without bringing MacPocket to the front. Publishes nothing unless something changed.
    private func schedulePermissionCheck(_ enabled: Bool) {
        if enabled, permissionWatch == nil {
            permissionWatch = AccessibilityTrustMonitor.shared.watch { [weak self] in self?.configureTap() }
        } else if !enabled {
            permissionWatch = nil
        }
    }


    /// A notched wheel event, on the main actor. Returns false to drop the event (replaced by a glide).
    func handleWheel(_ event: CGEvent) -> Bool {
        if MouseInputClaims.claims(event) { stopGlide(); return true }
        let excluded = NSWorkspace.shared.frontmostApplication?.bundleIdentifier.map(settings.excludedBundleIDs.contains) ?? false
        // A notch has no phases: each is decided on its own.
        if !excluded, Self.shouldReverse(event, settings: settings, origin: senders.origin(of:)) { Self.reverse(event) }
        guard !excluded else { return true }
        let plan = MouseScrollTransform.plan(vertical: Int32(clamping: event.getIntegerValueField(.scrollWheelEventDeltaAxis1)),
                                             horizontal: Int32(clamping: event.getIntegerValueField(.scrollWheelEventDeltaAxis2)),
                                             isContinuous: false,
                                             settings: settings, modifiers: Self.modifiers(event.flags))
        switch plan {
        case .pass:
            return true
        case let .lines(vertical, horizontal):
            // The HID event's own values follow the new signs, as `reverse` keeps them for the direction.
            let turned = (Self.opposite(Int64(vertical), event.getIntegerValueField(.scrollWheelEventDeltaAxis1)),
                          Self.opposite(Int64(horizontal), event.getIntegerValueField(.scrollWheelEventDeltaAxis2)))
            if turned.0 || turned.1 { HIDEventAccess.shared.negateScroll(of: event, vertical: turned.0, horizontal: turned.1) }
            event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: Int64(vertical))
            event.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: Int64(horizontal))
            // Apps that read point or fixed-point deltas must see the same distance.
            event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: Double(vertical))
            event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: Double(horizontal))
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(Double(vertical) * MouseScrollSettings.pointsPerLine))
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(Double(horizontal) * MouseScrollSettings.pointsPerLine))
            return true
        case let .glide(vertical, horizontal):
            let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
            if glideTarget != pid { stopGlide() }
            glideTarget = pid
            let duration = min(400, max(80, settings.smoothDurationMilliseconds))
            let frames = Int((Double(duration) / 1000 * Self.frameRate).rounded())
            scroller.add(vertical: vertical, horizontal: horizontal, frames: frames)
            startGlide()
            return false
        }
    }

    nonisolated static func opposite(_ new: Int64, _ old: Int64) -> Bool { (new > 0 && old < 0) || (new < 0 && old > 0) }

    /// Whether the event's device has a chosen direction other than the one macOS gave the event.
    nonisolated static func shouldReverse(_ event: CGEvent, settings: MouseScrollSettings, origin: (CGEvent) -> PointerEventOrigin) -> Bool {
        // Without the flag the direction macOS gave the event is unknown, so it is left alone.
        guard settings.choosesDirection, let flag = invertedFromDeviceField else { return false }
        let device = ScrollDirectionPolicy.device(isContinuous: event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0,
                                                  origin: origin(event))
        return ScrollDirectionPolicy.shouldFlip(device: device, eventIsNatural: event.getIntegerValueField(flag) != 0, settings: settings)
    }

    /// Negates every delta an app may read, both axes, and the inverted-from-device flag, so the event looks as if
    /// macOS had the other setting. Line deltas first: writing them makes the system recompute the point deltas.
    nonisolated static func reverse(_ event: CGEvent, hid: HIDEventAccess = .shared) {
        let lines = [CGEventField.scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2].map { ($0, event.getIntegerValueField($0)) }
        let fixed = [CGEventField.scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2].map { ($0, event.getDoubleValueField($0)) }
        let points = [CGEventField.scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2].map { ($0, event.getIntegerValueField($0)) }
        for (field, value) in lines { event.setIntegerValueField(field, value: -value) }
        for (field, value) in fixed { event.setDoubleValueField(field, value: -value) }
        for (field, value) in points { event.setIntegerValueField(field, value: -value) }
        if let flag = invertedFromDeviceField { event.setIntegerValueField(flag, value: event.getIntegerValueField(flag) == 0 ? 1 : 0) }
        hid.negateScroll(of: event)
    }

    static func modifiers(_ flags: CGEventFlags) -> MouseScrollModifiers {
        var modifiers: MouseScrollModifiers = []
        if flags.contains(.maskAlternate) { modifiers.insert(.option) }
        if flags.contains(.maskShift) { modifiers.insert(.shift) }
        return modifiers
    }

    private func startGlide() {
        guard frameTimer == nil else { return }
        let timer = Timer(timeInterval: 1 / Self.frameRate, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.glideFrame() }
        }
        RunLoop.main.add(timer, forMode: .common)
        frameTimer = timer
    }

    private func glideFrame() {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == glideTarget else { stopGlide(); return }
        let step = scroller.nextFrame()
        if step.vertical != 0 || step.horizontal != 0,
           let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                               wheel1: Int32(step.vertical.rounded()), wheel2: Int32(step.horizontal.rounded()), wheel3: 0) {
            event.setIntegerValueField(.eventSourceUserData, value: Self.marker)
            event.post(tap: .cgSessionEventTap)
        }
        if scroller.isIdle {
            frameTimer?.invalidate()
            frameTimer = nil
        }
    }

    private func stopGlide() {
        frameTimer?.invalidate()
        frameTimer = nil
        scroller = SmoothScroller()
        glideTarget = nil
    }
}

#if DEBUG
extension MouseScrollService {
    var moduleDiagnosticResources: [String: Int] { ["observer": (activationObserver == nil ? 0 : 1) + (workspaceObserver == nil ? 0 : 1) + (systemDirectionObserver == nil ? 0 : 1), "tap": tapActive ? 1 : 0, "timer": frameTimer?.isValid == true ? 1 : 0, "permissionTimer": permissionWatch == nil ? 0 : 1] }
}
#endif
