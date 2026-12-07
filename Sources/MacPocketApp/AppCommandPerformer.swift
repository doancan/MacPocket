@preconcurrency import ApplicationServices
import AppKit
import MacPocketCore

/// One menu element as read in a single round trip.
struct AppMenuNode<Element> {
    let title: String
    let enabled: Bool
    /// An Option (or other modifier) variant shown in place of its primary item while the key is held, such as
    /// Finder's "Show Inspector" behind "Get Info". Never a match: the person did not ask for the variant.
    let isAlternate: Bool
    let children: [Element]
}

/// The app an action was aimed at, captured on the main thread when it fired.
struct AppCommandTarget: Equatable, Sendable {
    /// nil when the menus must not be read (MacPocket itself).
    let processID: pid_t?
    let bundleID: String?
}

/// What pressing a menu item reported. A timeout does not mean nothing happened: the app may have acted and
/// answered late, so it is never retried or followed by a key.
enum AppMenuPressResult: Equatable { case pressed, stale, unconfirmed }

/// Synchronous Accessibility transport, used only on the performer's queue. Element references never leave it.
protocol AppMenuAccess {
    associatedtype Element
    func menuBar(processID: pid_t) -> Element?
    /// nil when the element is gone or did not answer in time.
    func node(_ element: Element) -> AppMenuNode<Element>?
    func press(_ element: Element) -> AppMenuPressResult
}

/// Finds and presses the frontmost app's menu item for a command, remembering per process what it found and,
/// for a while, that it found nothing. Not thread-safe: its owner confines it to one queue.
struct AppMenuCommandResolver<Access: AppMenuAccess> {
    enum Outcome: Equatable { case pressed, keys(KeyCombo), unconfirmed, nothing }
    typealias Target = AppCommandTarget
    private struct CacheKey: Hashable { let processID: pid_t; let command: AppCommand }

    /// Menu bar > bar item > menu > item > submenu > item > submenu > item: two nested submenus below a menu,
    /// which covers Xcode's View > Navigators > Show Navigator with one level to spare.
    static var maximumDepth: Int { 7 }
    static var maximumVisited: Int { 2_500 }
    static var maximumChildren: Int { 300 }
    /// A hung app answers nothing; give up after a few timeouts instead of waiting on every item.
    static var maximumFailedReads: Int { 3 }
    /// How long "no enabled item" is believed. Rotation steps and repeated presses in an app without the item go
    /// straight to the key instead of walking every menu again; a menu that gains the item is seen after this.
    static var missLifetime: TimeInterval { 10 }

    let access: Access
    /// Monotonic seconds; injected so the miss lifetime is testable.
    private let now: () -> TimeInterval
    private var cache: [CacheKey: Access.Element] = [:]
    private var misses: [CacheKey: TimeInterval] = [:]

    init(access: Access, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.access = access
        self.now = now
    }

    mutating func perform(_ command: AppCommand, on target: Target) -> Outcome {
        perform(command, on: target, retryingStale: true)
    }

    mutating func forget(processID: pid_t) {
        cache = cache.filter { $0.key.processID != processID }
        misses = misses.filter { $0.key.processID != processID }
    }

    var cachedCount: Int { cache.count }
    var missCount: Int { misses.count }

    private mutating func perform(_ command: AppCommand, on target: Target, retryingStale: Bool) -> Outcome {
        let key = target.processID.map { CacheKey(processID: $0, command: command) }
        let resolution = AppCommandCatalog.resolve(command, bundleID: target.bundleID) { titles -> Access.Element? in
            guard let key else { return nil }
            if let cached = cache[key], isPressable(cached, titles: titles) { return cached }
            cache[key] = nil
            if let missed = misses[key], now() - missed < Self.missLifetime { return nil }
            let found = findItem(titles: titles, processID: key.processID)
            misses[key] = found == nil ? now() : nil
            return found
        }
        switch resolution {
        case .keys(let combo): return .keys(combo)
        case .nothing: return .nothing
        case .menuItem(let item):
            guard let key else { return .nothing }
            switch access.press(item) {
            case .pressed:
                cache[key] = item
                return .pressed
            case .unconfirmed:
                cache[key] = nil
                return .unconfirmed
            case .stale:
                cache[key] = nil
                return retryingStale ? perform(command, on: target, retryingStale: false) : .nothing
            }
        }
    }

    private func isPressable(_ element: Access.Element, titles: [String]) -> Bool {
        guard let node = access.node(element) else { return false }
        return node.enabled && !node.isAlternate && node.children.isEmpty && AppCommandCatalog.matches(node.title, anyOf: titles)
    }

    /// Breadth-first over the menus, skipping the Apple menu. Returns the first enabled, primary leaf item with a
    /// known title.
    private func findItem(titles: [String], processID: pid_t) -> Access.Element? {
        guard let bar = access.menuBar(processID: processID), let barNode = access.node(bar) else { return nil }
        var frontier = barNode.children.dropFirst().prefix(Self.maximumChildren).map { ($0, 1) }
        var index = 0, failures = 0
        while index < frontier.count, index < Self.maximumVisited {
            let (element, depth) = frontier[index]
            index += 1
            guard let node = access.node(element) else {
                failures += 1
                if failures >= Self.maximumFailedReads { return nil }
                continue
            }
            if node.children.isEmpty {
                if node.enabled, !node.isAlternate, AppCommandCatalog.matches(node.title, anyOf: titles) { return element }
            } else if depth < Self.maximumDepth {
                frontier += node.children.prefix(Self.maximumChildren).map { ($0, depth + 1) }
            }
        }
        return nil
    }
}

struct AXAppMenuAccess: AppMenuAccess {
    static let timeout: Float = 0.25

    func menuBar(processID: pid_t) -> AXUIElement? {
        guard AXIsProcessTrusted() else { return nil }
        let application = AXUIElementCreateApplication(processID)
        AXUIElementSetMessagingTimeout(application, Self.timeout)
        return Self.element(application, kAXMenuBarAttribute)
    }

    func node(_ element: AXUIElement) -> AppMenuNode<AXUIElement>? {
        AXUIElementSetMessagingTimeout(element, Self.timeout)
        var values: CFArray?
        // An alternate item names the primary item it stands in for; a primary item has no such attribute.
        let attributes = [kAXTitleAttribute, kAXEnabledAttribute, kAXChildrenAttribute, "AXMenuItemPrimaryUIElement"] as CFArray
        guard AXUIElementCopyMultipleAttributeValues(element, attributes, AXCopyMultipleAttributeOptions(rawValue: 0), &values) == .success,
              let list = values as? [Any], list.count == 4 else { return nil }
        // A missing attribute comes back as an AXValue error, not as the expected type.
        let children = (list[2] as? [AXUIElement]) ?? []
        return AppMenuNode(title: list[0] as? String ?? "", enabled: (list[1] as? NSNumber)?.boolValue == true,
                           isAlternate: CFGetTypeID(list[3] as AnyObject) == AXUIElementGetTypeID(), children: children)
    }

    func press(_ element: AXUIElement) -> AppMenuPressResult {
        AXUIElementSetMessagingTimeout(element, Self.timeout)
        switch AXUIElementPerformAction(element, kAXPressAction as CFString) {
        case .success: return .pressed
        case .invalidUIElement, .actionUnsupported, .illegalArgument: return .stale
        default: return .unconfirmed
        }
    }

    /// The focused element of the app that has keyboard focus, read with a bounded timeout. The system-wide element
    /// only names the focused application; the slow question goes to that app's own element, whose timeout does
    /// not change MacPocket's global one.
    static func focusedElement() -> TypingGuard.FocusedElement? {
        guard AXIsProcessTrusted(),
              let application = element(AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute) else { return nil }
        AXUIElementSetMessagingTimeout(application, timeout)
        guard let focused = element(application, kAXFocusedUIElementAttribute) else { return nil }
        AXUIElementSetMessagingTimeout(focused, timeout)
        var values: CFArray?
        let attributes = [kAXRoleAttribute, kAXSubroleAttribute, "AXEditableAncestor"] as CFArray
        guard AXUIElementCopyMultipleAttributeValues(focused, attributes, AXCopyMultipleAttributeOptions(rawValue: 0), &values) == .success,
              let list = values as? [Any], list.count == 3 else { return nil }
        // A missing attribute comes back as an AXValue error; only an element means editable content.
        return .init(role: list[0] as? String, subrole: list[1] as? String,
                     isEditable: CFGetTypeID(list[2] as AnyObject) == AXUIElementGetTypeID())
    }

    private static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success, let value,
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
    }
}

/// One unit of work for the performer's queue.
enum AppCommandRequest: Equatable, Sendable {
    case command(AppCommand, AppCommandTarget)
    /// A key posted unless a text input has focus.
    case keys(KeyCombo)
}

/// Carries out requests; called only on the performer's queue, one at a time.
protocol AppCommandExecuting: AnyObject {
    func execute(_ request: AppCommandRequest)
    func forget(processID: pid_t)
}

/// The real executor: menu items through Accessibility, keys through the session event tap.
final class SystemAppCommandExecutor: AppCommandExecuting {
    private var resolver = AppMenuCommandResolver(access: AXAppMenuAccess())

    func execute(_ request: AppCommandRequest) {
        switch request {
        case .keys(let combo): postKeysUnlessTyping(combo)
        case .command(let command, let target):
            switch resolver.perform(command, on: target) {
            case .keys(let combo): postKeysUnlessTyping(combo)
            case .pressed, .unconfirmed, .nothing: break
            }
        }
    }

    func forget(processID: pid_t) { resolver.forget(processID: processID) }

    /// Posts a key unless it has no ⌘/⌃/⌥ and a text input has focus, where it would be typed instead.
    private func postKeysUnlessTyping(_ combo: KeyCombo) {
        let focused = TypingGuard.needsFocusCheck(combo) ? AXAppMenuAccess.focusedElement() : nil
        guard TypingGuard.allowsKeys(combo, focused: focused) else { return }
        for event in SystemInputActions.keyEvents(for: combo) { event.post(tap: .cgSessionEventTap) }
    }
}

/// Runs app commands and focus-guarded keys on one serial background queue, so a slow or hung app never blocks
/// the main thread. `executor` is used only on `queue`; `requests` is guarded by `lock`.
final class AppCommandPerformer: @unchecked Sendable {
    static let shared = AppCommandPerformer(executor: SystemAppCommandExecutor())
    /// Distinct requests allowed to wait; repeats of the last one are counted instead (`CoalescingRequestQueue`).
    static let waitingLimit = 8

    private let queue = DispatchQueue(label: "MacPocket.appCommands", qos: .userInitiated)
    private let lock = NSLock()
    private var requests = CoalescingRequestQueue<AppCommandRequest>(limit: AppCommandPerformer.waitingLimit)
    private let executor: any AppCommandExecuting
    private var terminationObserver: NSObjectProtocol?

    init(executor: any AppCommandExecuting) {
        self.executor = executor
        terminationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: nil) { [weak self] notification in
            guard let processID = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier,
                  let self else { return }
            queue.async { self.executor.forget(processID: processID) }
        }
    }

    deinit {
        if let terminationObserver { NSWorkspace.shared.notificationCenter.removeObserver(terminationObserver) }
    }

    /// Resolves the command for the app that was frontmost when the action fired.
    @MainActor func perform(_ command: AppCommand) {
        let application = NSWorkspace.shared.frontmostApplication
        let processID = application?.processIdentifier
        submit(.command(command, AppCommandTarget(processID: processID == ProcessInfo.processInfo.processIdentifier ? nil : processID,
                                                  bundleID: application?.bundleIdentifier)))
    }

    /// Posts a key unless it has no ⌘/⌃/⌥ and a text input has focus, where it would be typed instead.
    func postKeys(_ combo: KeyCombo) { submit(.keys(combo)) }

    func submit(_ request: AppCommandRequest) {
        guard lock.withLock({ requests.submit(request) }) == .added else { return }
        queue.async { [self] in
            guard let entry = lock.withLock({ requests.next() }) else { return }
            for _ in 0..<entry.count { executor.execute(entry.request) }
        }
    }
}
