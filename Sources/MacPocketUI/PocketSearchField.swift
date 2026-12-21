import SwiftUI
import MacPocketShared

/// Search field used on every page: fixed 30 pt height, magnifier, clear button, accent focus ring.
/// Pass the page's FocusState binding to keep ⌘F (pocketFind) focusing working.
package struct PocketSearchField: View {
    let prompt: LocalizedStringKey
    @Binding var text: String
    var focus: FocusState<Bool>.Binding?
    @FocusState private var ownFocus: Bool

    package init(_ prompt: LocalizedStringKey, text: Binding<String>, focus: FocusState<Bool>.Binding? = nil) {
        self.prompt = prompt
        _text = text
        self.focus = focus
    }

    private var isFocused: Bool { focus?.wrappedValue ?? ownFocus }

    package var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isFocused ? Color.accentColor : Color.primary)
                .accessibilityHidden(true)
            field
            if !text.isEmpty {
                Button { text = ""; if let focus { focus.wrappedValue = true } else { ownFocus = true } } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Aramayı temizle")
                .accessibilityLabel("Aramayı temizle")
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .modifier(PocketSearchFieldSurface())
        .pocketFocusRing(isFocused, in: Capsule())
        .animation(.easeOut(duration: 0.12), value: isFocused)
    }

    @ViewBuilder private var field: some View {
        let textField = TextField(prompt, text: $text)
            .textFieldStyle(.plain)
            .font(.body)
            .accessibilityLabel(Text(prompt))
            .onExitCommand { text = "" }
        if let focus { textField.focused(focus) } else { textField.focused($ownFocus) }
    }
}

/// An interactive glass capsule (a quiet fill when the field sits on a glass surface such as a popover).
/// Untinted: the focus ring and the accent magnifier already show focus, and a tint belongs to prominence.
/// Show Borders draws the edge a custom control needs; the system button styles do this themselves.
private struct PocketSearchFieldSurface: ViewModifier {
    @Environment(\.accessibilityShowBorders) private var showBorders

    func body(content: Content) -> some View {
        content
            .contentShape(Capsule())
            .adaptiveGlass(.regular.interactive(), in: .capsule)
            .overlay { if showBorders { Capsule().strokeBorder(.primary.opacity(0.6), lineWidth: 1) } }
    }
}

extension Notification.Name {
    package static let pocketFind = Notification.Name("MacPocket.find")
}
