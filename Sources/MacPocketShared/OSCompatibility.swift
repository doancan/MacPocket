import SwiftUI

// MacPocket runs on macOS 26 and 27. SwiftUI APIs introduced in macOS 27 go through the helpers here, each with
// the closest macOS 26 equivalent, so the call sites stay free of availability checks and macOS 27 keeps the
// newer API unchanged.

public extension View {
    /// The bordered text field with a rounded-rectangle border: `.bordered` plus
    /// `textInputBorderShape(.roundedRectangle)` on macOS 27, `.roundedBorder` on macOS 26 (the same look there;
    /// macOS 27 folds it into the bordered style).
    @ViewBuilder
    func pocketRoundedTextField() -> some View {
        if #available(macOS 27, *) {
            textFieldStyle(.bordered).textInputBorderShape(.roundedRectangle)
        } else {
            textFieldStyle(.roundedBorder)
        }
    }
}
