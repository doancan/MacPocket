import Combine
import XCTest
@testable import MacPocketApp
import MacPocketCore

/// A module that is off disappears from navigation: its pages and tools are not listed, links to them open
/// Settings › Modules on the module, and the page on screen gives way to the overview when it is switched off.
@MainActor
final class ModuleNavigationTests: XCTestCase {
    private final class Modules {
        var available: Set<PocketModule>
        var shown: [PocketModule] = []
        let changes = PassthroughSubject<Set<PocketModule>, Never>()
        init(_ available: Set<PocketModule>) { self.available = available }

        @MainActor var access: PocketModuleAccess {
            PocketModuleAccess(available: { self.available }, show: { self.shown.append($0) },
                               changes: changes.eraseToAnyPublisher())
        }

        func switchOff(_ module: PocketModule) {
            available.remove(module)
            changes.send(available)
        }
    }

    private let everything = Set(PocketModule.allCases)

    func testLinksToAModuleThatIsOffOpenItsSettingsInstead() {
        let modules = Modules(everything.subtracting([.ssh, .networkTools, .clipboard]))
        let navigation = PocketNavigation(launch: LaunchDestination(page: .overview), modules: modules.access)
        navigation.select(.ssh)
        navigation.open(NetworkTab.ports)
        navigation.open(.clipboard)
        XCTAssertEqual(navigation.page, .overview)
        XCTAssertNil(navigation.tool)
        XCTAssertEqual(modules.shown, [.ssh, .networkTools, .clipboard])
        navigation.open(.screenshot)
        XCTAssertEqual(navigation.tool, .screenshot, "Modules that are on open as before")
    }

    func testMouseStaysWhileEitherOfItsModulesIsOn() {
        let modules = Modules(everything.subtracting([.mouseButtons]))
        let navigation = PocketNavigation(launch: LaunchDestination(page: .overview), modules: modules.access)
        navigation.open(MouseTab.buttons)
        XCTAssertEqual(modules.shown, [.mouseButtons], "The buttons tab belongs to the buttons module alone")
        navigation.open(MouseTab.scrolling)
        XCTAssertEqual(navigation.tool, .mouse)
        XCTAssertEqual(navigation.mouseTab, .scrolling)
    }

    func testLaunchPageOfAModuleThatIsOffOpensTheOverview() {
        let modules = Modules(everything.subtracting([.developer, .screenshot]))
        XCTAssertEqual(PocketNavigation(launch: LaunchDestination(page: .developer), modules: modules.access).page, .overview)
        let tool = PocketNavigation(launch: LaunchDestination(page: .tools, tool: .screenshot), modules: modules.access)
        XCTAssertEqual(tool.page, .overview)
        XCTAssertNil(tool.tool)
        XCTAssertTrue(modules.shown.isEmpty, "Launching never opens Settings on its own")
    }

    func testPageOnScreenGivesWayWhenItsModuleIsSwitchedOff() {
        let modules = Modules(everything)
        let navigation = PocketNavigation(launch: LaunchDestination(page: .benchmark), modules: modules.access)
        modules.switchOff(.ssh)
        XCTAssertEqual(navigation.page, .benchmark, "Another module going away changes nothing")
        modules.switchOff(.benchmark)
        XCTAssertEqual(navigation.page, .overview)
        navigation.open(.shelf)
        modules.switchOff(.shelf)
        XCTAssertEqual(navigation.page, .overview)
        XCTAssertNil(navigation.tool)
    }

    func testEveryCatalogEntryLeadsSomewhereAndKnowsItsModules() {
        for tool in HubTool.catalog {
            XCTAssertNotNil(CatalogTarget(catalogID: tool.id), "\(tool.id) opens nothing")
        }
        XCTAssertEqual(CatalogTarget.owners(ofCatalogID: "clipboard"), [.clipboard])
        XCTAssertEqual(CatalogTarget.owners(ofCatalogID: "mouse"), [.mouseButtons, .mouseScroll])
        XCTAssertEqual(CatalogTarget.owners(ofCatalogID: "mouse-scroll"), [.mouseScroll])
        XCTAssertEqual(CatalogTarget.owners(ofCatalogID: "bluetooth-battery"), [.bluetoothBattery])
        XCTAssertEqual(CatalogTarget.owners(ofCatalogID: NetworkTab.ports.id), [.networkTools])
        XCTAssertEqual(CatalogTarget.owners(ofCatalogID: DeveloperTab.toolchain.id), [.developer])
        XCTAssertTrue(CatalogTarget.owners(ofCatalogID: "peripherals").isEmpty, "USB ve Thunderbolt is part of the core app")
        XCTAssertTrue(CatalogTarget.owners(ofCatalogID: "practical-tools").isEmpty)
    }

    func testListsLeaveOutWhatBelongsToModulesThatAreOff() {
        let hub = HubTool.shown(available: []).map(\.id)
        XCTAssertTrue(hub.contains("practical-tools"))
        XCTAssertFalse(hub.contains("clipboard"))
        XCTAssertFalse(hub.contains("mouse"))
        XCTAssertEqual(HubTool.shown(available: everything).count, HubTool.catalog.count)

        let sections = PocketSidebarSection.visible(available: [])
        let pages = sections.flatMap(\.pages)
        XCTAssertFalse(pages.contains(.ssh))
        XCTAssertFalse(pages.contains(.developer))
        XCTAssertFalse(pages.contains(.benchmark))
        XCTAssertTrue(pages.contains(.overview))
        XCTAssertFalse(sections.contains { $0.id == "connection" }, "A section left empty goes too")
        XCTAssertEqual(PocketSidebarSection.visible(available: everything).flatMap(\.pages), PocketSidebarSection.all.flatMap(\.pages))

        let search = SidebarSearchIndex.shared
        XCTAssertTrue(search.results(for: "ssh").contains { $0.destination == .page(.ssh) })
        XCTAssertFalse(search.results(for: "ssh", available: []).contains { $0.destination == .page(.ssh) })
        XCTAssertFalse(search.results(for: "wi-fi", available: []).contains { $0.destination == .tool(NetworkTab.wifi.id) })
    }

    func testMenuBarItemsBelongToTheirModules() {
        XCTAssertEqual(MenuBarModule.weather.owningModule, .weather)
        XCTAssertEqual(MenuBarModule.aiUsage.owningModule, .aiUsage)
        XCTAssertEqual(MenuBarModule.bluetooth.owningModule, .bluetoothBattery)
        XCTAssertNil(MenuBarModule.network.owningModule, "The network reading works without the network tools module")
        XCTAssertNil(MenuBarModule.cpu.owningModule)
    }
}
