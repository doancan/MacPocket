import MacPocketCore
import SwiftUI

/// Tools → Fare: buttons, scrolling and pointer of a mouse, one tab each.
struct MouseView: View {
    @Binding var tab: MouseTab

    var body: some View {
        switch tab {
        case .buttons, .pointer: MouseButtonsView()
        case .scrolling: MouseScrollView()
        }
    }
}
