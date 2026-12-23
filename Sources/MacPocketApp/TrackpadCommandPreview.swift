import AppKit
import MacPocketCore

/// What a tab or sidebar command runs in a profile's app, as its row on the Trackpad page says it.
enum TrackpadCommandPreviewState: Equatable, Sendable {
    case resolved(AppCommandPreview)
    /// The app is not running: its menus cannot be read.
    case notRunning
    /// MacPocket has no Accessibility permission: no app's menus can be read.
    case needsAccessibility

    /// The row's secondary line; nil when there is nothing worth saying (the menus could not be read).
    var localizedText: String? {
        switch self {
        case .resolved(.menuItem(let path)): path.joined(separator: " › ")
        case .resolved(.keys(let combo)): String(localized: "\(combo.displayName) kısayolu")
        case .resolved(.mouseButton(let number)):
            number == 3 ? String(localized: "Farenin geri tuşu") : number == 4 ? String(localized: "Farenin ileri tuşu")
                : String(localized: "Fare tuşu \(number + 1)")
        case .resolved(.notFound): String(localized: "Bu uygulamada bulunamadı")
        case .resolved(.unreadable): nil
        case .notRunning: String(localized: "Uygulama açıkken gösterilir")
        case .needsAccessibility: String(localized: "Erişilebilirlik izni verilince gösterilir")
        }
    }
}

/// Resolves previews for the page. The page asks only while a profile is shown.
@MainActor protocol TrackpadCommandPreviewing: AnyObject {
    func previews(for bundleID: String, commands: Set<AppCommand>) async -> [AppCommand: TrackpadCommandPreviewState]
}

/// Answers nothing: for services that must never read another app (tests, renders without a stand-in).
@MainActor final class InertTrackpadCommandPreviewer: TrackpadCommandPreviewing {
    func previews(for bundleID: String, commands: Set<AppCommand>) async -> [AppCommand: TrackpadCommandPreviewState] { [:] }
}

/// Reads the app's menus through the same resolver gestures use, but never presses anything, on its own background
/// queue so a slow app neither blocks the main thread nor delays a real gesture's command. Answers are kept per
/// process and command for `lifetime` (a menu item's title changes as a sidebar shows and hides) and dropped when
/// the process quits; an unreadable answer is never kept.
@MainActor final class AppCommandPreviewer: TrackpadCommandPreviewing {
    static let lifetime: TimeInterval = 30
    private struct Key: Hashable { let processID: pid_t; let command: AppCommand }

    private let queue = DispatchQueue(label: "MacPocket.appCommandPreview", qos: .utility)
    private let resolve: @Sendable (AppCommand, AppCommandTarget) -> AppCommandPreview
    private let runningProcess: (String) -> pid_t?
    private let now: () -> TimeInterval
    private var cache: [Key: (preview: AppCommandPreview, at: TimeInterval)] = [:]
    private var terminationObserver: NSObjectProtocol?

    init(resolve: @escaping @Sendable (AppCommand, AppCommandTarget) -> AppCommandPreview = { command, target in
             AppMenuCommandResolver(access: AXAppMenuAccess()).preview(command, on: target)
         },
         runningProcess: @escaping (String) -> pid_t? = { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first?.processIdentifier },
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.resolve = resolve
        self.runningProcess = runningProcess
        self.now = now
        terminationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] notification in
            guard let processID = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier else { return }
            MainActor.assumeIsolated { self?.forget(processID: processID) }
        }
    }

    isolated deinit {
        if let terminationObserver { NSWorkspace.shared.notificationCenter.removeObserver(terminationObserver) }
    }

    func forget(processID: pid_t) {
        cache = cache.filter { $0.key.processID != processID }
    }

    func previews(for bundleID: String, commands: Set<AppCommand>) async -> [AppCommand: TrackpadCommandPreviewState] {
        guard !commands.isEmpty else { return [:] }
        guard let processID = runningProcess(bundleID) else { return Dictionary(uniqueKeysWithValues: commands.map { ($0, .notRunning) }) }
        var result: [AppCommand: TrackpadCommandPreviewState] = [:]
        var missing: [AppCommand] = []
        let time = now()
        for command in commands.sorted(by: { $0.rawValue < $1.rawValue }) {
            if let entry = cache[Key(processID: processID, command: command)], time - entry.at < Self.lifetime {
                result[command] = .resolved(entry.preview)
            } else {
                missing.append(command)
            }
        }
        guard !missing.isEmpty else { return result }
        let target = AppCommandTarget(processID: processID, bundleID: bundleID,
                                      readsMenus: processID != ProcessInfo.processInfo.processIdentifier, navigationFallback: .keys)
        let resolve = resolve, wanted = missing
        let resolved: [(AppCommand, AppCommandPreview)] = await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: wanted.map { ($0, resolve($0, target)) }) }
        }
        let answeredAt = now()
        for (command, preview) in resolved {
            result[command] = .resolved(preview)
            if preview != .unreadable { cache[Key(processID: processID, command: command)] = (preview, answeredAt) }
        }
        return result
    }

    var cachedCount: Int { cache.count }
}
