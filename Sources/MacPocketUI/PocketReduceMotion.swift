import AppKit
import SwiftUI

/// System Reduce Motion, or the app's own override in Settings → Appearance.
@propertyWrapper
package struct PocketReduceMotion: DynamicProperty {
    @Environment(\.accessibilityReduceMotion) private var system
    @AppStorage(PocketReduceMotion.preferenceKey) private var override = false
    package static let preferenceKey = "MacPocket.reduceMotion"
    package var wrappedValue: Bool { system || override }
    package init() {}

    /// For AppKit code outside a view.
    package static var isEnabled: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || UserDefaults.standard.bool(forKey: Self.preferenceKey)
    }
}
