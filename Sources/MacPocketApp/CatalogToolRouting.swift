import AppKit
import MacPocketCore
import os
import SwiftUI

extension PocketModel {
    /// Opens what a catalog id leads to (`CatalogTarget`). A destination whose module is off opens Settings › Modules
    /// instead (`PocketNavigation`); an unknown id opens nothing.
    func openCatalogTool(_ id: String) {
        guard let target = CatalogTarget(catalogID: id) else { return }
        open(target)
    }

    func open(_ target: CatalogTarget) {
        switch target {
        case .page(let page): navigation.select(page)
        case .tool(let tool): navigation.open(tool)
        case .mouse(let tab): navigation.open(tab)
        case .network(let tab): navigation.open(tab)
        case .disk(let tab): navigation.open(tab)
        case .performance(let tab): navigation.open(tab)
        case .developer(let tab): navigation.open(tab)
        case .applications(let section):
            applications.section = section
            navigation.select(.applications)
        case .menuBar(let module):
            guard navigation.admits(target.owners) else { return }
            navigation.openMenuBar(module: module)
        case .downloadsMap:
            areaMap.use(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true), mode: .large)
            navigation.open(DiskManagerTab.lens)
        case .duplicatesMap:
            areaMap.mode = .duplicates
            navigation.open(DiskManagerTab.lens)
        case .staleFilesMap:
            areaMap.mode = .stale
            navigation.open(DiskManagerTab.lens)
        }
    }
}

/// Opens a destination in the main window, the way `OpenWindowAction` opens a window: a page reads it with
/// `@Environment(\.openCatalogTarget)` instead of reaching the app's model, and `PocketRootView` sets it.
struct OpenCatalogTargetAction {
    private let handler: @MainActor (CatalogTarget) -> Void

    init(_ handler: @escaping @MainActor (CatalogTarget) -> Void) { self.handler = handler }

    @MainActor func callAsFunction(_ target: CatalogTarget) { handler(target) }

    /// A view hosted outside `PocketRootView` without the action: a link that silently did nothing would look
    /// broken, so the missing value stops a debug build and is logged in a release one.
    static let missing = OpenCatalogTargetAction { target in
        Logger(subsystem: "com.doancan.MacPocket", category: "Navigation")
            .fault("openCatalogTarget is not set in this view's environment; \(String(describing: target), privacy: .public) was not opened")
        assertionFailure("openCatalogTarget is not set in this view's environment")
    }
}

extension EnvironmentValues {
    @Entry var openCatalogTarget = OpenCatalogTargetAction.missing
}
