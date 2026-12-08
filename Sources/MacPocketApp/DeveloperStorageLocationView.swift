import SwiftUI

/// Geliştirici › Depolama Yeri: where developer tools keep their large folders. Filled in by the storage
/// location feature; until then the tab says what it will hold.
struct DeveloperStorageLocationView: View {
    var body: some View {
        PocketEmptyState(title: "Depolama Yeri", systemImage: DeveloperTab.storageLocation.symbol,
                         detail: "Geliştirici araçlarının büyük klasörlerini harici diske taşıma burada yer alacak.")
    }
}
