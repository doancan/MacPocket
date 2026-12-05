import MacPocketCore
import SwiftUI

/// Tools → Trackpad.
struct TrackpadView: View {
    var body: some View {
        PocketPageHeading(title: "Trackpad", subtitle: "", icon: "rectangle.and.hand.point.up.left")
            .pocketPage()
    }
}
