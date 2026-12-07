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
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = multiple
        return panel.runModal() == .OK ? panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier } : []
    }
}
