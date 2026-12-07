import AppKit

/// An app's display name and location, looked up once per bundle identifier: the pages that list apps (Fare ›
/// Tuşlar and Kaydırma, Trackpad) redraw often, and Launch Services lookups are not free.
@MainActor enum InstalledApp {
    struct Entry { let name: String; let url: URL? }
    private static var cache: [String: Entry] = [:]

    static func named(_ bundleID: String) -> Entry {
        if let entry = cache[bundleID] { return entry }
        let entry: Entry
        if bundleID == Bundle.main.bundleIdentifier {
            entry = Entry(name: Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "MacPocket", url: Bundle.main.bundleURL)
        } else {
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            entry = Entry(name: url.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? bundleID, url: url)
        }
        cache[bundleID] = entry
        return entry
    }

    /// Asks for apps in an open panel that starts in /Applications; their bundle identifiers, or none when cancelled.
    static func choose(multiple: Bool) -> [String] {
        let panel = applicationPanel(multiple: multiple)
        return panel.runModal() == .OK ? bundleIDs(in: panel) : []
    }

    /// The same question as a sheet on `window`, so the panel stays with the window that asked.
    static func choose(multiple: Bool, attachedTo window: NSWindow?) async -> [String] {
        let panel = applicationPanel(multiple: multiple)
        return await panel.present(attachedTo: window) == .OK ? bundleIDs(in: panel) : []
    }

    private static func applicationPanel(multiple: Bool) -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = multiple
        return panel
    }

    private static func bundleIDs(in panel: NSOpenPanel) -> [String] {
        panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
    }
}

extension NSSavePanel {
    /// A sheet on `window` while it is visible; app-modal otherwise (no window to attach to).
    @MainActor func present(attachedTo window: NSWindow?) async -> NSApplication.ModalResponse {
        guard let window, window.isVisible, window.attachedSheet == nil else { return runModal() }
        return await withCheckedContinuation { continuation in
            beginSheetModal(for: window) { continuation.resume(returning: $0) }
        }
    }
}
