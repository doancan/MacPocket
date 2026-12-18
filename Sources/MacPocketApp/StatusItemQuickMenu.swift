import Foundation
import MacPocketCore

/// What the right-click menu of a Stats Bar item lists, kept apart from AppKit so it can be checked.
enum StatusItemQuickMenu {
    enum Entry: Equatable {
        case openMainWindow, settings, commandBar, shelf, separator
        case pauseMonitoring, resumeMonitoring
        /// A submenu of Window Layout's size presets for the window in front (the menu leaves that app in front).
        case windowSizes([WindowSizePreset])
        /// The clicked module's options on the Stats Bar page; nil for the grouped item, which opens the page.
        case customize(MenuBarModule?)
        case quit

        /// nil for a separator.
        var title: LocalizedStringResource? {
            switch self {
            case .openMainWindow: "MacPocket’ı aç"
            case .settings: "Ayarlar"
            case .commandBar: "Komut Çubuğu’nu Aç"
            case .shelf: "Dosya Rafı’nı Aç"
            case .separator: nil
            case .pauseMonitoring: "İzlemeyi Duraklat"
            case .resumeMonitoring: "İzlemeyi Sürdür"
            case .windowSizes: "Öndeki Pencereyi Boyutlandır"
            case .customize: "Bu Öğeyi Özelleştir…"
            case .quit: "MacPocket’tan çık"
            }
        }

        var keyEquivalent: String {
            switch self {
            case .settings: ","
            case .quit: "q"
            default: ""
            }
        }
    }

    /// `sizePresets` are offered only when Window Layout runs and is turned on; pass [] otherwise.
    static func entries(for key: String, available: Set<PocketModule>, paused: Bool, sizePresets: [WindowSizePreset] = []) -> [Entry] {
        var entries: [Entry] = [.openMainWindow, .settings]
        if available.contains(.commandBar) { entries.append(.commandBar) }
        if available.contains(.shelf) { entries.append(.shelf) }
        if available.contains(.windowLayout), !sizePresets.isEmpty { entries.append(.windowSizes(sizePresets)) }
        entries += [.separator, paused ? .resumeMonitoring : .pauseMonitoring, .customize(MenuBarModule(rawValue: key)), .separator, .quit]
        return entries
    }
}
