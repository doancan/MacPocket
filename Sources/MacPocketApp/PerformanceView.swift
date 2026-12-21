import MacPocketCore
import MacPocketProcesses
import MacPocketUI
import SwiftUI

/// Sistem İzleme: a heading and three tabs. Each tab is its own view, so a sample only
/// redraws the tab on screen; the process list is sampled only while the Görev Yöneticisi tab is showing.
struct PerformanceView: View {
    let model: PocketModel
    @ObservedObject private var navigation: PocketNavigation
    @ObservedObject private var modules = PocketModuleRuntime.shared
    /// ⌘F while another tab is showing: the Görev Yöneticisi tab is not mounted yet, so it picks the request up
    /// when it appears.
    @State private var focusProcessSearch = false
    /// Kept here so the list's search, scope, sort and selection survive a look at another tab.
    @State private var processList = ProcessListState()

    init(model: PocketModel) {
        self.model = model
        navigation = model.navigation
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketPageHeading(title: "Sistem İzleme", subtitle: "İşlemci, GPU, bellek, süreçler ve termal durumun canlı ölçümü.",
                              icon: PocketPage.performance.icon) {
                // Nothing while the measurement is live; only the unusual state is worth a badge.
                if model.paused { PocketStatusBadge(text: "Duraklatıldı", systemImage: "pause.circle", tone: .warning) }
            }
            .pocketPageSections(PerformanceTab.allCases.map { GlassTab(id: $0, title: $0.localizedTitle, symbol: $0.symbol) },
                                selection: Binding(get: { navigation.performanceTab }, set: { navigation.open($0) }), label: "Bölüm")
            switch navigation.performanceTab {
            case .overview: scrolling { PerformanceOverviewTab(model: model, openProcessesByMemory: openProcessesByMemory) }
            case .cpu: scrolling { PerformanceCPUTab(model: model) }
            case .processes:
                ProcessesView(model: model, state: processList, focusSearch: $focusProcessSearch,
                              forgottenGuard: modules.available.contains(.forgottenProcesses) ? .shared : nil,
                              finishWatcher: .shared)
            }
        }
        .pocketPage()
        .onReceive(NotificationCenter.default.publisher(for: .pocketFind)) { _ in
            if navigation.performanceTab != .processes { navigation.open(PerformanceTab.processes) }
            focusProcessSearch = true
        }
    }

    private func openProcessesByMemory() {
        processList.sortKey = "memory"
        processList.sortAscending = false
        navigation.open(PerformanceTab.processes)
    }

    private func scrolling<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView { content().frame(maxWidth: .infinity, alignment: .topLeading) }
    }
}

// MARK: - Genel Bakış

private struct PerformanceOverviewTab: View {
    let model: PocketModel
    let openProcessesByMemory: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xl) {
            ResourceStrip(model: model)
            MemorySwapCard(system: model.system, openProcessesByMemory: openProcessesByMemory)
            PocketSensorsCard(system: model.system)
            Text("Grafikler yalnız bu oturumda toplanan son \(PocketModel.sampleCapacity) örneği gösterir.")
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }
}
