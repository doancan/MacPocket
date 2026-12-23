@preconcurrency import ApplicationServices
import AppKit
import Carbon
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
    let processID: pid_t?
    let bundleID: String?
    /// false for MacPocket itself, whose menus are never read this way.
    var readsMenus = true
    /// What Back and Forward send when the app's menus have no item for them.
    var navigationFallback = NavigationFallback.mouseButton
}

/// A key to post, with the character a built-in command forces on its key-down (see
/// `SystemInputActions.commandCharacter(for:)`).
struct KeyPost: Equatable, Sendable {
    let combo: KeyCombo
    var character: String?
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
    enum Outcome: Equatable { case pressed, keys(KeyCombo), mouseButton(Int), unconfirmed, nothing }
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
    /// The reopen item per process, enabled or not: its enabled state is the answer, read again at every use.
    private var reopenItems: [pid_t: Access.Element] = [:]
    /// Processes whose menus had no reopen item at all, and when that was seen.
    private var reopenMisses: [pid_t: TimeInterval] = [:]
    private static var reopenTitles: Set<String> { AppCommandCatalog.normalizedTitles(AppCommandCatalog.reopenClosedTitles) }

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
        reopenItems[processID] = nil
        reopenMisses[processID] = nil
    }

    /// Whether the target's reopen item (`AppCommandCatalog.reopenClosedTitles`) is enabled now: false when the
    /// menus have no such item, nil when they could not be read to the end or are MacPocket's own. The item is
    /// remembered per process, whatever its state, so later uses cost one read; "no item" is believed for
    /// `missLifetime`, as for commands.
    mutating func reopenClosedItemEnabled(on target: Target) -> Bool? {
        guard target.readsMenus, let processID = target.processID else { return nil }
        let titles = Self.reopenTitles
        if let cached = reopenItems[processID], let node = access.node(cached), !node.isAlternate, node.children.isEmpty,
           AppCommandCatalog.matches(node.title, anyOfNormalized: titles) {
            return node.enabled
        }
        reopenItems[processID] = nil
        if let missed = reopenMisses[processID], now() - missed < Self.missLifetime { return false }
        switch findItem(titles: titles, processID: processID, acceptsDisabled: true) {
        case .found(let item, _, let enabled):
            reopenMisses[processID] = nil
            reopenItems[processID] = item
            return enabled
        case .notFound:
            reopenMisses[processID] = now()
            return false
        case .incomplete:
            return nil
        }
    }

    var cachedCount: Int { cache.count }
    var missCount: Int { misses.count }

    private mutating func perform(_ command: AppCommand, on target: Target, retryingStale: Bool) -> Outcome {
        let key = target.readsMenus ? target.processID.map { CacheKey(processID: $0, command: command) } : nil
        let scope = AppCommandCatalog.menuScope(for: command)
        // A scoped command (back, forward) whose item is there but disabled has nowhere to go now: no fallback.
        var foundDisabled = false
        let resolution = AppCommandCatalog.resolve(command, bundleID: target.bundleID,
                                                   navigationFallback: target.navigationFallback) { catalogTitles -> Access.Element? in
            guard let key else { return nil }
            // Folded once here rather than for every menu item the walk compares.
            let titles = AppCommandCatalog.normalizedTitles(catalogTitles)
            if let cached = cache[key], isPressable(cached, titles: titles) { return cached }
            cache[key] = nil
            if let missed = misses[key], now() - missed < Self.missLifetime { return nil }
            switch findItem(titles: titles, processID: key.processID, acceptsDisabled: scope != nil, scope: scope) {
            case .found(_, _, false):
                // Not remembered as a miss: the item is enabled again as soon as there is somewhere to go.
                misses[key] = nil
                foundDisabled = true
                return nil
            case .found(let item, _, true):
                misses[key] = nil
                return item
            case .notFound:
                misses[key] = now()
                return nil
            case .incomplete:
                // A read failed or timed out: the item may be there, so the next press looks again.
                return nil
            }
        }
        switch resolution {
        case .keys(let combo): return foundDisabled ? .nothing : .keys(combo)
        case .mouseButton(let number): return foundDisabled ? .nothing : .mouseButton(number)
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

    private func isPressable(_ element: Access.Element, titles: Set<String>) -> Bool {
        guard let node = access.node(element) else { return false }
        return node.enabled && !node.isAlternate && node.children.isEmpty && AppCommandCatalog.matches(node.title, anyOfNormalized: titles)
    }

    /// What the command would run in the target app now, without pressing anything or touching the caches: the
    /// same preset, menu walk and fallback as `perform`. `unreadable` when the walk could not finish (no
    /// Accessibility, a timeout), so "not found" is said only after every read answered.
    func preview(_ command: AppCommand, on target: Target) -> AppCommandPreview {
        var incomplete = false
        let resolution = AppCommandCatalog.resolve(command, bundleID: target.bundleID,
                                                   navigationFallback: target.navigationFallback) { titles -> [String]? in
            guard target.readsMenus, let processID = target.processID else { return nil }
            switch findItem(titles: AppCommandCatalog.normalizedTitles(titles), processID: processID,
                            scope: AppCommandCatalog.menuScope(for: command)) {
            case .found(_, let path, _): return path
            case .notFound: return nil
            case .incomplete:
                incomplete = true
                return nil
            }
        }
        switch resolution {
        case .menuItem(let path): return .menuItem(path)
        case .keys(let combo): return incomplete ? .unreadable : .keys(combo)
        case .mouseButton(let number): return incomplete ? .unreadable : .mouseButton(number)
        case .nothing: return incomplete ? .unreadable : .notFound
        }
    }

    private enum WalkResult { case found(Access.Element, path: [String], enabled: Bool), notFound, incomplete }

    /// Breadth-first over the menus, skipping the Apple menu, for the first enabled, primary leaf item with a known
    /// title. `notFound` only when every element read answered. The path names the item and the titled menus above
    /// it (a menu's own container has no title). With `acceptsDisabled`, a disabled item is the answer when no enabled
    /// one follows. With `scope`, only the top-level menus it names are walked.
    private func findItem(titles: Set<String>, processID: pid_t, acceptsDisabled: Bool = false, scope: [String]? = nil) -> WalkResult {
        guard let bar = access.menuBar(processID: processID), let barNode = access.node(bar) else { return .incomplete }
        let scope = scope.map(AppCommandCatalog.normalizedTitles)
        var frontier = barNode.children.dropFirst().prefix(Self.maximumChildren).map { ($0, 1, [String]()) }
        var index = 0, failures = 0
        var disabled: WalkResult?
        while index < frontier.count, index < Self.maximumVisited {
            let (element, depth, path) = frontier[index]
            index += 1
            guard let node = access.node(element) else {
                failures += 1
                if failures >= Self.maximumFailedReads { return .incomplete }
                continue
            }
            if node.children.isEmpty {
                if !node.isAlternate, AppCommandCatalog.matches(node.title, anyOfNormalized: titles) {
                    if node.enabled { return .found(element, path: path + [node.title], enabled: true) }
                    if acceptsDisabled, disabled == nil { disabled = .found(element, path: path + [node.title], enabled: false) }
                }
            } else if depth < Self.maximumDepth {
                // Depth 1 is a menu bar item: its title names the top-level menu.
                if depth == 1, let scope, !AppCommandCatalog.matches(node.title, anyOfNormalized: scope) { continue }
                let childPath = node.title.isEmpty ? path : path + [node.title]
                frontier += node.children.prefix(Self.maximumChildren).map { ($0, depth + 1, childPath) }
            }
        }
        if failures > 0 { return .incomplete }
        return disabled ?? .notFound
    }
}

struct AXAppMenuAccess: AppMenuAccess {
    static let timeout: Float = 0.25

    /// `primary` is the item's AXMenuItemPrimaryUIElement value: an alternate points at another item.
    static func isAlternate(primary: AnyObject, of element: AXUIElement) -> Bool {
        CFGetTypeID(primary) == AXUIElementGetTypeID() && !CFEqual(primary, element)
    }

    func menuBar(processID: pid_t) -> AXUIElement? {
        guard AXIsProcessTrusted() else { return nil }
        let application = AXUIElementCreateApplication(processID)
        AXUIElementSetMessagingTimeout(application, Self.timeout)
        return Self.element(application, kAXMenuBarAttribute)
    }

    func node(_ element: AXUIElement) -> AppMenuNode<AXUIElement>? {
        AXUIElementSetMessagingTimeout(element, Self.timeout)
        var values: CFArray?
        // An alternate item names the primary item it stands in for. macOS 27 also sets the attribute on every
        // ordinary item, pointing at the item itself, so only a reference to another item marks an alternate.
        let attributes = [kAXTitleAttribute, kAXEnabledAttribute, kAXChildrenAttribute, "AXMenuItemPrimaryUIElement"] as CFArray
        guard AXUIElementCopyMultipleAttributeValues(element, attributes, AXCopyMultipleAttributeOptions(rawValue: 0), &values) == .success,
              let list = values as? [Any], list.count == 4 else { return nil }
        // A missing attribute comes back as an AXValue error, not as the expected type.
        let children = (list[2] as? [AXUIElement]) ?? []
        return AppMenuNode(title: list[0] as? String ?? "", enabled: (list[1] as? NSNumber)?.boolValue == true,
                           isAlternate: Self.isAlternate(primary: list[3] as AnyObject, of: element), children: children)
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

/// What a command would run in an app, as the Trackpad page shows it beside a profile's rows.
enum AppCommandPreview: Equatable, Sendable {
    /// The menu item's path from the menu bar, such as ["View", "Show Sidebar"].
    case menuItem([String])
    case keys(KeyCombo)
    /// The mouse button posted instead (Core Graphics button number).
    case mouseButton(Int)
    /// Every menu was read: no item, no preset and no shared key.
    case notFound
    /// The menus could not be read to the end (no Accessibility, an app that did not answer).
    case unreadable
}

/// One unit of work for the performer's queue.
enum AppCommandRequest: Equatable, Sendable {
    case command(AppCommand, AppCommandTarget)
    /// ⇧⌘T, or ⌘T when the target has no enabled reopen item.
    case reopenOrNewTab(AppCommandTarget)
    /// A key posted unless it would type into a text input.
    case keys(KeyPost)
}

/// Carries out requests; called only on the performer's queue, one at a time.
protocol AppCommandExecuting: AnyObject {
    func execute(_ request: AppCommandRequest)
    func forget(processID: pid_t)
}

/// Resolves commands through the menus and posts keys behind the typing guard. The system is reached only through
/// `access` and `environment`, so tests drive it with fakes.
final class AppCommandExecutor<Access: AppMenuAccess>: AppCommandExecuting {
    struct Environment {
        var frontmostProcessID: () -> pid_t?
        var focusedElement: () -> TypingGuard.FocusedElement?
        var secureInputEnabled: () -> Bool
        var post: (KeyPost) -> Void
        /// Presses and releases a mouse button at the pointer.
        var postMouseButton: (Int) -> Void
    }

    private var resolver: AppMenuCommandResolver<Access>
    private let environment: Environment

    init(access: Access, environment: Environment, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        resolver = AppMenuCommandResolver(access: access, now: now)
        self.environment = environment
    }

    func execute(_ request: AppCommandRequest) {
        switch request {
        case .keys(let post): postUnlessTyping(post)
        case .command(let command, let target):
            let outcome = resolver.perform(command, on: target)
            // A key or click goes to whatever is frontmost now; if another app came forward since the action fired,
            // it would act on the wrong app.
            switch outcome {
            case .keys(let combo):
                guard environment.frontmostProcessID() == target.processID else { return }
                postUnlessTyping(KeyPost(combo: combo, character: AppCommandCatalog.keyCharacter(for: command)))
            case .mouseButton(let number):
                guard environment.frontmostProcessID() == target.processID else { return }
                environment.postMouseButton(number)
            case .pressed, .unconfirmed, .nothing:
                return
            }
        case .reopenOrNewTab(let target):
            let action = AppCommandCatalog.reopenOrNewTabAction(reopenAvailable: resolver.reopenClosedItemEnabled(on: target))
            guard let combo = MouseButtonBinding(action).keyCombo, environment.frontmostProcessID() == target.processID else { return }
            postUnlessTyping(KeyPost(combo: combo, character: SystemInputActions.commandCharacter(for: action)))
        }
    }

    func forget(processID: pid_t) { resolver.forget(processID: processID) }

    private func postUnlessTyping(_ post: KeyPost) {
        if TypingGuard.needsFocusCheck(post.combo) {
            let secure = environment.secureInputEnabled()
            let focused = secure ? nil : environment.focusedElement()
            guard TypingGuard.allowsKeys(post.combo, focused: focused, secureInput: secure) else { return }
        }
        environment.post(post)
    }
}

extension AppCommandExecutor where Access == AXAppMenuAccess {
    static func system(frontmost: FrontmostProcessTracker) -> AppCommandExecutor {
        AppCommandExecutor(access: AXAppMenuAccess(), environment: .init(
            frontmostProcessID: { frontmost.processID },
            focusedElement: AXAppMenuAccess.focusedElement,
            secureInputEnabled: { IsSecureEventInputEnabled() },
            post: { post in for event in SystemInputActions.keyEvents(for: post) { event.post(tap: .cgSessionEventTap) } },
            postMouseButton: { number in for event in SystemInputActions.mouseButtonEvents(number: number) { event.post(tap: .cgSessionEventTap) } }))
    }
}

/// The frontmost app's process, readable from any thread; NSWorkspace's own property belongs to the main thread.
final class FrontmostProcessTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var current: pid_t?
    private var observer: NSObjectProtocol?

    @MainActor init() {
        current = NSWorkspace.shared.frontmostApplication?.processIdentifier
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: nil) { [weak self] notification in
            let processID = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            self?.lock.withLock { self?.current = processID }
        }
    }

    deinit {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }

    var processID: pid_t? { lock.withLock { current } }
}

/// Runs app commands and every synthetic key on one serial background queue, so a slow or hung app never blocks
/// the main thread and keys keep the order they were pressed in. `executor` is used only on `queue`; `requests`
/// is guarded by `lock`.
final class AppCommandPerformer: @unchecked Sendable {
    @MainActor static let shared = AppCommandPerformer(executor: AppCommandExecutor.system(frontmost: FrontmostProcessTracker()))
    /// Distinct requests allowed to wait.
    static let waitingLimit = 8
    /// Repeats of the last waiting request that are still run (a rotation's steps); more are dropped.
    static let repeatLimit = 12

    private let queue = DispatchQueue(label: "MacPocket.appCommands", qos: .userInitiated)
    private let lock = NSLock()
    private var requests = CoalescingRequestQueue<AppCommandRequest>(limit: AppCommandPerformer.waitingLimit,
                                                                      repeatLimit: AppCommandPerformer.repeatLimit)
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
    @MainActor func perform(_ command: AppCommand, navigationFallback: NavigationFallback) {
        var target = Self.frontmostTarget()
        target.navigationFallback = navigationFallback
        submit(.command(command, target))
    }

    /// Reopens what the frontmost app closed last, or opens a new tab when it has nothing to reopen.
    @MainActor func reopenOrNewTab() { submit(.reopenOrNewTab(Self.frontmostTarget())) }

    @MainActor private static func frontmostTarget() -> AppCommandTarget {
        let application = NSWorkspace.shared.frontmostApplication
        let processID = application?.processIdentifier
        return AppCommandTarget(processID: processID, bundleID: application?.bundleIdentifier,
                                readsMenus: processID != ProcessInfo.processInfo.processIdentifier)
    }

    func postKeys(_ post: KeyPost) { submit(.keys(post)) }

    func submit(_ request: AppCommandRequest) {
        guard lock.withLock({ requests.submit(request) }) == .added else { return }
        queue.async { [self] in
            guard let entry = lock.withLock({ requests.next() }) else { return }
            for _ in 0..<entry.count { executor.execute(entry.request) }
        }
    }
}
