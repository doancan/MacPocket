import AppKit
import SwiftUI
import MacPocketShared
import MacPocketUI

enum PocketAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    /// Follows the macOS appearance unless the user picks one.
    static let defaultValue = PocketAppearance.system
    var id: String { rawValue }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// Each module has its own color identity, as in System Settings.
extension PocketPage {
    var tint: Color {
        switch self {
        case .overview: PocketTheme.brand
        case .performance: Color(hex: 0x00A6C8)
        case .power: PocketTheme.power
        case .diskManager: PocketTheme.disk
        case .applications: Color(hex: 0x7B5CFF)
        case .tools: Color(hex: 0x5F6B7E)
        case .network: Color(hex: 0x5E5CE6)
        case .ssh: Color(hex: 0x22A55B)
        case .menuBar: Color(hex: 0x3B7BFF)
        case .benchmark: Color(hex: 0xE5484D)
        case .developer: Color(hex: 0xD6457F)
        }
    }
}

extension Notification.Name {
    static let pocketFind = Notification.Name("MacPocket.find")
    /// Focuses the sidebar's page and tool search.
    static let pocketSidebarSearch = Notification.Name("MacPocket.sidebarSearch")
    static let pocketQuickLook = Notification.Name("MacPocket.quickLook")
}

@MainActor
func showPocketWindow(_ openWindow: OpenWindowAction) {
    openWindow(id: "main")
    NSApp.activate(ignoringOtherApps: true)
}
