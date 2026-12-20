import SwiftUI

/// Rounded-square icon with a vertical gradient and a white glyph (System Settings style).
/// Icon tile sizes by role, so the same kind of element looks the same on every page.
package enum PocketIconSize {
    /// Page heading.
    package static let page: CGFloat = 48
    /// Header of an inspector, detail view or confirmation.
    package static let feature: CGFloat = 40
    /// A row in a list or an item card.
    package static let item: CGFloat = 32
    /// Card headers and compact rows.
    package static let compact: CGFloat = 24
    /// Rows inside a menu bar popover.
    package static let inline: CGFloat = 18
}

package struct PocketIconTile: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 22

    package init(symbol: String, tint: Color, size: CGFloat = 22) {
        self.symbol = symbol
        self.tint = tint
        self.size = size
    }

    package var body: some View {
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
