import AppKit
import MacPocketCore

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
