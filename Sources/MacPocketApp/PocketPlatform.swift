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

/// Rounded-square icon with a vertical gradient and a white glyph (System Settings style).
/// Icon tile sizes by role, so the same kind of element looks the same on every page.
enum PocketIconSize {
    /// Page heading.
    static let page: CGFloat = 48
    /// Header of an inspector, detail view or confirmation.
    static let feature: CGFloat = 40
    /// A row in a list or an item card.
    static let item: CGFloat = 32
    /// Card headers and compact rows.
    static let compact: CGFloat = 24
    /// Rows inside a menu bar popover.
    static let inline: CGFloat = 18
}

struct PocketIconTile: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 22

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.52, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background {
                // Tint plus a white sheen at the top.
                RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).fill(tint)
                    .overlay {
                        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                            .fill(LinearGradient(colors: [.white.opacity(0.24), .clear], startPoint: .top, endPoint: .bottom))
                    }
            }
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                    .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
            }
            .shadow(color: tint.opacity(size > 30 ? 0.35 : 0.2), radius: size > 30 ? 8 : 2, y: size > 30 ? 4 : 1)
            .accessibilityHidden(true)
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
