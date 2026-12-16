import XCTest
@testable import MacPocketCore
import MacPocketTestSupport

final class ModuleCatalogTests: XCTestCase {
    private let pageModules: [PocketModule] = [.aiUsage, .weather, .ssh, .developer, .benchmark, .networkTools, .forgottenProcesses]

    func testMissingAndUnreadableValuesKeepEveryModuleOn() {
        let defaults = temporaryDefaults()
        XCTAssertEqual(PocketModule.available(in: defaults), Set(PocketModule.allCases), "An existing installation keeps everything")
        defaults.set("no", forKey: PocketModule.ssh.availabilityKey)
        defaults.set(Data([1, 2]), forKey: PocketModule.weather.availabilityKey)
        XCTAssertTrue(PocketModule.ssh.isAvailable(in: defaults), "A corrupt value never turns a module off")
        XCTAssertTrue(PocketModule.weather.isAvailable(in: defaults))
        defaults.set(false, forKey: PocketModule.developer.availabilityKey)
        XCTAssertEqual(PocketModule.available(in: defaults), Set(PocketModule.allCases).subtracting([.developer]))
    }

    func testPageModulesUseTheSameKeyScheme() {
        for module in pageModules {
            XCTAssertEqual(module.availabilityKey, "MacPocket.modules.\(module.rawValue).available")
            XCTAssertTrue(module.availabilityKey.hasPrefix("MacPocket."), "Settings export and reset cover MacPocket.* keys")
        }
        XCTAssertEqual(Set(PocketModule.allCases.map(\.availabilityKey)).count, PocketModule.allCases.count)
    }

    func testEveryModuleBelongsToOneShownCategory() {
        let grouped = PocketModuleCategory.allCases.flatMap(\.modules)
        XCTAssertEqual(grouped.count, PocketModule.allCases.count)
        XCTAssertEqual(Set(grouped), Set(PocketModule.allCases))
        for category in PocketModuleCategory.allCases { XCTAssertFalse(category.modules.isEmpty, "\(category) is empty") }
    }

    func testPresetsMatchExactlyTheirOwnSet() {
        for preset in PocketModulePreset.allCases {
            XCTAssertEqual(PocketModulePreset.matching(preset.modules), preset)
        }
        XCTAssertEqual(PocketModulePreset.matching(Set(PocketModule.allCases)), .everything)
        var custom = PocketModulePreset.essentials.modules
        custom.insert(.recorder)
        XCTAssertNil(PocketModulePreset.matching(custom), "One extra module makes the set custom")
        XCTAssertNil(PocketModulePreset.matching([]))
    }

    func testEssentialsIsLightAndDeveloperAddsDeveloperTools() {
        let essentials = PocketModulePreset.essentials.modules
        XCTAssertTrue(essentials.isSuperset(of: [.clipboard, .textSnippets, .windowSwitcher, .windowLayout, .forgottenProcesses]))
        XCTAssertTrue(essentials.isDisjoint(with: [.recorder, .mixer, .trackpad, .developer, .ssh, .aiUsage, .networkTools]))
        let developer = PocketModulePreset.developer.modules
        XCTAssertTrue(developer.isSuperset(of: essentials))
        XCTAssertEqual(developer.subtracting(essentials), [.developer, .networkTools, .ssh, .aiUsage])
    }

    func testPresetChangeListsWhatTurnsOffAndOnInCatalogOrder() {
        let all = Set(PocketModule.allCases)
        let change = PocketModulePreset.essentials.change(from: all)
        XCTAssertTrue(change.turningOn.isEmpty)
        XCTAssertEqual(change.turningOff, PocketModule.allCases.filter { !PocketModulePreset.essentials.modules.contains($0) })
        let back = PocketModulePreset.everything.change(from: PocketModulePreset.essentials.modules)
        XCTAssertEqual(back.turningOn, change.turningOff, "Undo turns back on exactly what the preset turned off")
        XCTAssertTrue(PocketModulePreset.everything.change(from: all).isEmpty)
        let mixed = PocketModuleChange(from: [.recorder, .clipboard], to: [.clipboard, .ssh])
        XCTAssertEqual(mixed.turningOff, [.recorder])
        XCTAssertEqual(mixed.turningOn, [.ssh])
    }

    func testVisibilityOfOwnedItems() {
        XCTAssertTrue(ModuleVisibility.isVisible(owners: [], available: []), "Core pages are always shown")
        XCTAssertFalse(ModuleVisibility.isVisible(owners: [.developer], available: [.ssh]))
        XCTAssertTrue(ModuleVisibility.isVisible(owners: [.mouseButtons, .mouseScroll], available: [.mouseScroll]),
                      "A tool spanning two modules stays while either is on")
        let items: [(String, Set<PocketModule>)] = [("overview", []), ("ssh", [.ssh]), ("developer", [.developer]), ("mouse", [.mouseButtons, .mouseScroll])]
        let shown = ModuleVisibility.visible(items, available: [.developer, .mouseButtons]) { $0.1 }.map(\.0)
        XCTAssertEqual(shown, ["overview", "developer", "mouse"])
    }

    func testBlockedDestinationNamesTheModuleToManage() {
        XCTAssertNil(ModuleVisibility.blockingModule(owners: [], available: []))
        XCTAssertNil(ModuleVisibility.blockingModule(owners: [.ssh], available: [.ssh]))
        XCTAssertEqual(ModuleVisibility.blockingModule(owners: [.ssh], available: []), .ssh)
        XCTAssertEqual(ModuleVisibility.blockingModule(owners: [.mouseScroll, .mouseButtons], available: []), .mouseButtons,
                       "The first owner in catalog order")
    }

    func testPermissionBadgesComeFromThePermissionMap() {
        XCTAssertEqual(PocketModule.screenshot.requiredPermissions, [.screenRecording])
        XCTAssertEqual(PocketModule.windowSwitcher.requiredPermissions, [.accessibility, .screenRecording])
        XCTAssertEqual(PocketModule.networkTools.requiredPermissions, [.location])
        XCTAssertTrue(PocketModule.forgottenProcesses.requiredPermissions.isEmpty, "Notifications are optional, not a requirement")
        XCTAssertTrue(PocketModule.developer.requiredPermissions.isEmpty)
    }

    @MainActor
    func testPageModulesStartLazilyAndStopOnlyWhenIdle() {
        let defaults = temporaryDefaults()
        for module in pageModules { defaults.set(false, forKey: module.availabilityKey) }
        var events: [String] = []
        var benchmarkRunning = true
        var bindings: [PocketModule: ModuleLifecycle.Binding] = [:]
        for module in pageModules {
            bindings[module] = .init(start: { events.append("start \(module.rawValue)") },
                                     stop: { events.append("stop \(module.rawValue)") },
                                     canStop: { module != .benchmark || !benchmarkRunning })
        }
        let lifecycle = ModuleLifecycle(defaults: defaults, bindings: bindings)
        lifecycle.reconcile()
        XCTAssertTrue(events.isEmpty, "Modules that are off never start at launch")
        XCTAssertTrue(lifecycle.setAvailable(.benchmark, true))
        XCTAssertTrue(lifecycle.setAvailable(.forgottenProcesses, true))
        XCTAssertEqual(events, ["start benchmark", "start forgottenProcesses"])
        XCTAssertFalse(lifecycle.setAvailable(.benchmark, false), "A running benchmark keeps its module on")
        XCTAssertTrue(PocketModule.benchmark.isAvailable(in: defaults))
        benchmarkRunning = false
        XCTAssertTrue(lifecycle.setAvailable(.benchmark, false))
        lifecycle.stopAll()
        XCTAssertEqual(events, ["start benchmark", "start forgottenProcesses", "stop benchmark", "stop forgottenProcesses"])
    }
}
