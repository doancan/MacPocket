import AppKit
@preconcurrency import ApplicationServices
import Foundation

/// Application-wide actions offered by the Dock preview header. They act on the application, not on a window,
/// so they work when it has no windows.
public enum DockApplicationCommand: String, CaseIterable, Sendable {
    case newWindow, hide, quit
}

public enum DockApplicationCommandError: Error, LocalizedError, Equatable {
    /// The application has no enabled ⌘N menu item.
    case noNewWindowItem
    /// The application refused the menu press.
    case newWindowFailed
    /// macOS could not ask the application to quit (Finder, for one, never quits this way).
    case quitRefused
    /// macOS could not hide the application.
    case hideRefused
    public var errorDescription: String? {
        switch self {
        case .noNewWindowItem: String(localized: "Bu uygulamanın ⌘N ile açılan bir Yeni menü öğesi yok.")
        case .newWindowFailed: String(localized: "Uygulama yeni pencere isteğine yanıt vermedi.")
        case .quitRefused: String(localized: "Uygulama kapatma isteğini kabul etmedi.")
        case .hideRefused: String(localized: "Uygulama gizlenemedi.")
        }
    }

    /// Hide and quit go to every process of the application; they count as done when any of them took the request.
    static func check(_ accepted: [Bool], for command: DockApplicationCommand) throws {
        guard !accepted.contains(true) else { return }
        switch command {
        case .quit: throw quitRefused
        case .hide: throw hideRefused
        case .newWindow: return
        }
    }
}

public protocol DockApplicationCommanding: Sendable {
    func perform(_ command: DockApplicationCommand, application: URL, processIDs: Set<Int32>) async throws
}

/// The system edge: NSRunningApplication for hide and quit, the application's own File › New Window menu item
/// (through Accessibility) for a new window. No synthetic key events are posted.
public struct DockApplicationCommander: DockApplicationCommanding {
    private static let messagingTimeout: Float = 0.25
    private static let newWindowKey = "N"
    /// kAXMenuItemCmdModifiersAttribute: 0 means ⌘ alone.
    private static let commandOnly = 0

    public init() {}

    public func perform(_ command: DockApplicationCommand, application: URL, processIDs: Set<Int32>) async throws {
        let processIDs = await Self.liveProcessIDs(processIDs, application: application)
        guard let first = processIDs.min() else { throw WindowCatalogError.expired }
        switch command {
        case .hide:
            // An app that is already hidden needs nothing more.
            let accepted = await MainActor.run {
                processIDs.map { NSRunningApplication(processIdentifier: $0).map { $0.isHidden || $0.hide() } == true }
            }
            try DockApplicationCommandError.check(accepted, for: .hide)
        case .quit:
            // A plain quit: the application asks about unsaved documents itself. Cancelling that later is the app's
            // own answer, which macOS does not report back.
            let accepted = await MainActor.run { processIDs.map { NSRunningApplication(processIdentifier: $0)?.terminate() == true } }
            try DockApplicationCommandError.check(accepted, for: .quit)
        case .newWindow:
            guard AXIsProcessTrusted() else { throw WindowCatalogError.permissionRequired }
            await MainActor.run { _ = NSRunningApplication(processIdentifier: first)?.activate() }
            try Self.pressNewWindowItem(pid: first)
        }
    }

    /// A pid is used only while it still belongs to the same application bundle; pids are reused after exit.
    private static func liveProcessIDs(_ processIDs: Set<Int32>, application: URL) async -> Set<Int32> {
        let expected = DockItemResolver.canonical(application)
        return await MainActor.run {
            processIDs.filter { pid in
                guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated, let url = app.bundleURL else { return false }
                return DockItemResolver.canonical(url) == expected
            }
        }
    }

    private static func pressNewWindowItem(pid: Int32) throws {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, messagingTimeout)
        guard let menuBar = element(application, kAXMenuBarAttribute) else { throw DockApplicationCommandError.noNewWindowItem }
        // The menu bar's top-level menus, then each menu's items: two levels covers File › New Window.
        for topLevel in children(menuBar) {
            for menu in children(topLevel) {
                for item in children(menu) where isNewWindowItem(item) {
                    // A menu item that opens a modal panel can outlast the messaging timeout while it still worked.
                    let result = AXUIElementPerformAction(item, kAXPressAction as CFString)
                    guard result == .success || result == .cannotComplete else { throw DockApplicationCommandError.newWindowFailed }
                    return
                }
            }
        }
        throw DockApplicationCommandError.noNewWindowItem
    }

    private static func isNewWindowItem(_ item: AXUIElement) -> Bool {
        guard (attribute(item, kAXMenuItemCmdCharAttribute) as? String)?.uppercased() == newWindowKey,
              (attribute(item, kAXMenuItemCmdModifiersAttribute) as? NSNumber)?.intValue == commandOnly else { return false }
        return (attribute(item, kAXEnabledAttribute) as? NSNumber)?.boolValue ?? true
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func element(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(element, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        guard let values = attribute(element, kAXChildrenAttribute) as? [AnyObject] else { return [] }
        return values.compactMap { value in
            CFGetTypeID(value) == AXUIElementGetTypeID() ? unsafeDowncast(value, to: AXUIElement.self) : nil
        }
    }
}
