import AppKit
import MacPocketUI
import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore
@testable import MacPocketProcesses

/// Writes images of every Sistem İzleme tab with this Mac's live data, for review. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor
final class PerformanceRenderTests: XCTestCase {
    func testEveryTabRendersAtEveryWidth() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let model = PocketModel(startMonitoring: false)
        // Process CPU and per-core load are rates: they need two samples.
        // Charts need at least two rates (the first sample has none), so take three.
        for index in 0..<3 {
            await model.refresh(includeProcesses: true)
            if index < 2 { try await Task.sleep(for: .seconds(2)) }
        }
        model.appPIDs = Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map(\.processIdentifier))
        for tab in PerformanceTab.allCases {
            model.navigation.open(tab)
            let files = try PageRenderHarness.render(PerformanceView(model: model), name: "performance-\(tab.rawValue)", into: directory)
            XCTAssertEqual(files.count, PageRenderHarness.Variant.standard.count)
        }
    }

    /// Task Manager's Sistem scope with this Mac's root and service-account processes.
    func testTaskManagerSystemScopeRenders() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let model = PocketModel(startMonitoring: false)
        await model.refresh(includeProcesses: true)
        let snapshot = try await model.processMonitor.snapshotAccountingForCPU(systemCPUPercent: nil)
        model.otherUserProcesses = snapshot.otherUserProcesses
        XCTAssertFalse(model.otherUserProcesses.isEmpty)
        let forgottenGuard: ForgottenGuardService? = PocketModuleRuntime.shared.available.contains(.forgottenProcesses) ? .shared : nil
        for scope in [ProcessScope.system, .all] {
            let state = ProcessListState()
            state.scope = scope
            let files = try PageRenderHarness.render(ProcessesView(model: model, state: state, focusSearch: .constant(false),
                                                                   forgottenGuard: forgottenGuard, finishWatcher: .shared).padding(24),
                                                     name: "task-manager-\(scope == .system ? "system" : "all")", into: directory)
            XCTAssertEqual(files.count, PageRenderHarness.Variant.standard.count)
        }
    }

    /// The GPU card with a made-up load, since an idle GPU draws empty rings.
    func testGPUCardRendersUnderLoad() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let gpu = GPUSnapshot(utilizationPercent: 64, rendererPercent: 52, tilerPercent: 23, memoryInUseBytes: 3_221_225_472,
                              model: "Apple M1 Max", coreCount: 24, allocatedMemoryBytes: 6_686_457_856, parameterBufferBytes: 187_039_744,
                              tiledSceneBytes: 1_671_168, splitSceneCount: 12, recoveryCount: 0)
        let files = try PageRenderHarness.render(GPUOverviewCard(gpu: gpu, physicalMemory: 34_359_738_368).padding(24),
                                                 name: "gpu-card", into: directory)
        XCTAssertEqual(files.count, PageRenderHarness.Variant.standard.count)
    }

    /// The whole İşlem Gücü tab, taller than the standard images (they cut the GPU row off) and at an ultrawide width.
    func testProcessorTabRendersWhole() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let model = PocketModel(startMonitoring: false)
        for index in 0..<3 {
            await model.refresh(includeProcesses: false)
            if index < 2 { try await Task.sleep(for: .seconds(2)) }
        }
        model.navigation.open(PerformanceTab.cpu)
        let variants = [PageRenderHarness.Variant(name: "narrow", width: 720, height: 1_300, dark: false),
                        PageRenderHarness.Variant(name: "medium", width: 1_000, height: 1_100, dark: false),
                        PageRenderHarness.Variant(name: "ultrawide", width: 3_100, height: 1_100, dark: false),
                        PageRenderHarness.Variant(name: "wide-dark", width: 1_400, height: 1_100, dark: true)]
        let files = try PageRenderHarness.render(PerformanceView(model: model), name: "processor-tab", into: directory, variants: variants)
        XCTAssertEqual(files.count, variants.count)
    }

    /// The core chart for chips this Mac is not: four cores to thirty-two, from a narrow window to an ultrawide display.
    func testCoreChartRendersForEveryChipSize() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let chips: [(efficiency: Int, performance: Int)] = [(4, 0), (4, 4), (2, 8), (4, 10), (8, 16), (8, 24)]
        let charts = VStack(spacing: PocketSpacing.l) {
            ForEach(Array(chips.enumerated()), id: \.offset) { _, chip in
                let count = chip.efficiency + chip.performance
                CoreLoadChart(percents: (0..<count).map { index in index == 1 ? 100 : Double((index * 37 + 9) % 97) },
                              topology: CPUTopology(kinds: (0..<count).map { $0 < chip.efficiency ? .efficiency : .performance }),
                              tint: PocketTheme.brand)
                    .pocketCard()
            }
        }
        .padding(24)
        let variants = [PageRenderHarness.Variant(name: "narrow", width: 720, height: 1_340, dark: false),
                        PageRenderHarness.Variant(name: "wide", width: 1_400, height: 1_340, dark: false),
                        PageRenderHarness.Variant(name: "ultrawide", width: 3_100, height: 1_340, dark: false),
                        PageRenderHarness.Variant(name: "medium-dark", width: 1_000, height: 1_340, dark: true)]
        let files = try PageRenderHarness.render(charts, name: "core-chart", into: directory, variants: variants)
        XCTAssertEqual(files.count, variants.count)
    }
}
