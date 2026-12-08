import SwiftUI

/// Geliştirici › Simülatörler.
struct DeveloperSimulatorsView: View {
    var body: some View {
        PocketEmptyState(title: "Simülatörler", systemImage: DeveloperTab.simulators.symbol,
                         detail: "iOS simülatörlerin burada listelenecek.")
    }
}
