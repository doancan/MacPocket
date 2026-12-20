import MacPocketShared
import SwiftUI

/// Primary and secondary buttons, applied app-wide as the default button style.
/// The system Liquid Glass styles (`.glassProminent` for the primary action, `.glass` otherwise), which
/// bring their own press, hover and shimmer feedback.
package struct PocketButtonStyle: PrimitiveButtonStyle {
    package enum Kind { case primary, secondary }
    let kind: Kind

    @ViewBuilder
    package func makeBody(configuration: Configuration) -> some View {
        switch kind {
        case .primary: Button(configuration).buttonStyle(.adaptiveGlassProminent)
        case .secondary: Button(configuration).buttonStyle(.adaptiveGlass)
        }
    }
}

extension PrimitiveButtonStyle where Self == PocketButtonStyle {
    package static var pocketPrimary: PocketButtonStyle { PocketButtonStyle(kind: .primary) }
    package static var pocketSecondary: PocketButtonStyle { PocketButtonStyle(kind: .secondary) }
}

extension View {
    /// A pop-up menu picker drawn in the primary text color. The app-wide accent tint made menu labels accent
    /// blue on a pale blue fill, which was hard to read in light mode and washed out in dark mode.
    package func pocketMenuPicker() -> some View {
        pickerStyle(.menu).tint(.primary)
    }
}
