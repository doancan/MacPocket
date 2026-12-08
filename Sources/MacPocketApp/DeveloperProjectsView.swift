import SwiftUI

/// Geliştirici › Projeler.
struct DeveloperProjectsView: View {
    var body: some View {
        PocketEmptyState(title: "Projeler", systemImage: DeveloperTab.projects.symbol,
                         detail: "Projelerinin git durumu burada listelenecek.")
    }
}
