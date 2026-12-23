import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI
import XCTest
@testable import MacPocketApp

/// Writes images of the Settings sidebar search (results, no results) and a marked row, in light and dark at 1x, for
/// review. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor
final class SettingsSearchRenderTests: XCTestCase {
    private func variants(width: CGFloat) -> [PageRenderHarness.Variant] {
        [PageRenderHarness.Variant(name: "light", width: width, height: 620, dark: false, scale: 1),
         PageRenderHarness.Variant(name: "dark", width: width, height: 620, dark: true, scale: 1)]
    }

    func testSidebarSearchAndAMarkedRowRender() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        var files: [URL] = []
        for (name, query) in [("results", "menü"), ("empty", "zzqx"), ("pages", "")] {
            files += try await PageRenderHarness.capture(PocketSettingsSidebar(navigation: PocketSettingsNavigation.shared, query: query) { _ in },
                                                         name: "settings-search-\(name)", into: directory, variants: variants(width: 240))
        }
        let marked = PocketMonitoringSettings(model: PocketModel(startMonitoring: false))
            .environment(\.settingsSearchHighlight, "monitoring.refresh")
        files += try await PageRenderHarness.capture(marked, name: "settings-search-marked", into: directory, variants: variants(width: 660))
        XCTAssertEqual(files.count, 8)
    }

    /// Opens every tool setting on its page and checks that its row, or one near it, is there to be marked; the rows a
    /// setting or this Mac's hardware hides are printed. Then images of marked rows in light and dark. The network scan,
    /// Homebrew and the cleaner are left out: showing them reads the network or the person's own files.
    func testToolSettingsAreMarkedOnTheirPages() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let model = PocketModel(startMonitoring: false)
        let skipped: [CatalogTarget] = [.network(.localNetwork), .developer(.homebrew), .disk(.systemData)]
        var hidden: [String] = []
        for target in CatalogTarget.settingsPages where !skipped.contains(target) && !target.searchItems.isEmpty {
            for item in target.searchItems {
                let rows = SettingsSearchRows()
                model.navigation.showingOffModules { model.open(target) }
                let window = host(page(target, model: model).environment(\.settingsSearchRows, rows)
                    .environment(\.settingsSearchTarget, SettingsSearchTarget(id: item.id)))
                RunLoop.main.run(until: Date().addingTimeInterval(0.15))
                if !rows.ids.contains(item.id) {
                    hidden.append(item.id)
                    XCTAssertNotNil(PocketSettingsIndex.shared.nearestRow(to: item.id, shown: rows.ids), "\(item.id) marks nothing")
                }
                window.contentView = nil
            }
        }
        print("Rows not shown on this Mac, marked near them: \(hidden.joined(separator: ", "))")
        let sizes = variants(width: 1_000)
        for (target, id) in [(CatalogTarget.tool(.screenshot), "screenshot.quickCopy"), (.tool(.recorder), "recorder.clicks"),
                             (.mouse(.buttons), "mouse.buttons.assignments"), (.tool(.clipboard), "clipboard.retention"),
                             (.page(.menuBar), "menuBar.units"), (.tool(.brightness), "brightness.target")] {
            model.navigation.showingOffModules { model.open(target) }
            let marked = page(target, model: model).environment(\.settingsSearchTarget, SettingsSearchTarget(id: id))
                .environment(\.settingsSearchHighlight, id)
            try PageRenderHarness.render(marked, name: "settings-search-\(id)", into: directory, variants: sizes)
        }
    }

    /// The whole path of a found setting: the page is opened, scrolled and marked, also when the row is hidden (PNG has no
    /// quality) and the nearest one stands in.
    func testAFoundSettingIsScrolledToAndMarked() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        // An animated scroll needs a window on a display, which these are not.
        UserDefaults.standard.set(true, forKey: PocketReduceMotion.preferenceKey)
        addTeardownBlock { UserDefaults.standard.removeObject(forKey: PocketReduceMotion.preferenceKey) }
        let model = PocketModel(startMonitoring: false)
        for id in ["clipboard.links", "switcher.trackpad.gesture", "screenshot.quality", "hidden.finder.QuitMenuItem", "dockPreview.excluded"] {
            for size in variants(width: 1_000) {
                model.show(setting: id)
                let target = try XCTUnwrap(PocketSettingsIndex.shared.entry(id: id)?.toolPage)
                let window = host(SettingsSearchReveal(accepts: { $0.toolPage != nil }) { page(target, model: model) }
                    .background(Color(nsColor: .windowBackgroundColor)))
                window.appearance = NSAppearance(named: size.dark ? .darkAqua : .aqua)
                // Long enough for the scroll and for a hidden row's stand-in, shorter than the mark stays.
                try await Task.sleep(for: .milliseconds(1_500))
                XCTAssertNil(PocketSettingsNavigation.shared.highlight, "the page took the request")
                let view = try XCTUnwrap(window.contentView)
                let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    .write(to: directory.appendingPathComponent("settings-search-found-\(id)-\(size.name).png"))
                window.contentView = nil
            }
        }
    }

    private func host(_ view: some View) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1_000, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = NSHostingView(rootView: view.frame(width: 1_000, height: 900))
        window.contentView = content
        content.layoutSubtreeIfNeeded()
        return window
    }

    @ViewBuilder private func page(_ target: CatalogTarget, model: PocketModel) -> some View {
        switch target {
        case .tool(let tool): ToolPage(tool: tool, navigation: model.navigation)
        case .mouse: ToolPage(tool: .mouse, navigation: model.navigation)
        case .network: NetworkManagementView(model: model)
        case .disk: DiskManagerView(model: model)
        case .performance: PerformanceView(model: model)
        case .developer: DeveloperView(model: model)
        case .applications: ApplicationsView(model: model.applications)
        case .page(.power): PowerManagementView(model: model)
        default: MenuBarStudioView(model: model)
        }
    }
}
