import MacPocketCore
import SwiftUI

package extension EnvironmentValues {
    /// The id of the settings row a search result just opened; it is marked for a moment, then cleared.
    @Entry var settingsSearchHighlight: String?
}

package extension View {
    /// Makes this settings row the place a search result for `item` scrolls to and marks; nil leaves the row as it
    /// is (a list where only the first row stands for its section).
    func settingsSearchAnchor(_ item: SettingsSearchItem?) -> some View {
        modifier(SettingsSearchAnchor(id: item?.id))
    }
}

private struct SettingsSearchAnchor: ViewModifier {
    let id: String?
    @Environment(\.settingsSearchHighlight) private var highlight

    func body(content: Content) -> some View {
        if let id {
            content
                .id(id)
                // A grouped form ignores `listRowBackground`; a tint just around the row's content shows instead.
                .background {
                    if highlight == id {
                        RoundedRectangle(cornerRadius: PocketRadius.small)
                            .fill(Color.accentColor.opacity(0.14))
                            .padding(.horizontal, -PocketSpacing.s)
                            .padding(.vertical, -PocketSpacing.xs)
                    }
                }
        } else {
            content
        }
    }
}
