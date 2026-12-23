import SwiftUI

public extension Color {
    /// The color as text on a page, a card or its own pale fill: pulled toward the label color, so it stays readable
    /// in both appearances. The plain system colors measure as low as 2.3 : 1 on white.
    var readableText: Color { mix(with: .primary, by: 0.55) }
}
