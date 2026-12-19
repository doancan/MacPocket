import os
import SwiftUI

/// One spacing scale for every screen; values follow the macOS 8-pt rhythm. The larger steps shrink
/// with the "compact" card density (Settings → Appearance); the window content is rebuilt when it changes.
package enum PocketSpacing {
    package static let xxs: CGFloat = 2
    package static let xs: CGFloat = 4
    package static let s: CGFloat = 8
    package static var m: CGFloat { 12 * PocketDensity.current.scale }
    package static var l: CGFloat { 16 * PocketDensity.current.scale }
    package static var xl: CGFloat { 24 * PocketDensity.current.scale }
    package static var xxl: CGFloat { 32 * PocketDensity.current.scale }
    /// Outer padding of a detail page.
    package static var page: CGFloat { 24 * PocketDensity.current.scale }
}

package enum PocketRadius {
    package static let small: CGFloat = 6
    package static let medium: CGFloat = 10
    package static let large: CGFloat = 14
}

package enum PocketDensity: String, CaseIterable, Identifiable {
    case comfortable, compact
    package static let preferenceKey = "MacPocket.density"
    package var id: String { rawValue }
    package var localizedTitle: LocalizedStringKey { self == .comfortable ? "Rahat" : "Sıkı" }
    package var scale: CGFloat { self == .comfortable ? 1 : 0.75 }
    /// Read ~1,500 times per screen redraw through `PocketSpacing`, so it comes from memory, not UserDefaults.
    /// `PocketAppearanceRoot` calls `update(_:)` when the setting changes, before it rebuilds the window content.
    package static var current: PocketDensity {
        cache.withLock { value in
            if let value { return value }
            let loaded = stored
            value = loaded
            return loaded
        }
    }

    package static func update(_ density: PocketDensity) { cache.withLock { $0 = density } }

    private static let cache = OSAllocatedUnfairLock<PocketDensity?>(initialState: nil)

    private static var stored: PocketDensity {
        PocketDensity(rawValue: UserDefaults.standard.string(forKey: preferenceKey) ?? "") ?? .comfortable
    }
}
