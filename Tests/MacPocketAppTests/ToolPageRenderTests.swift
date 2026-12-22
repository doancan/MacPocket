import SwiftUI
import MacPocketTestSupport
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// Writes images of the Araçlar hub and of every tool page, light and dark, for review. Opt-in
/// (`MACPOCKET_RENDER_DIR`). The pages are drawn from their current state; nothing is started or changed.
@MainActor
final class ToolPageRenderTests: XCTestCase {
    private let variants = [PageRenderHarness.Variant(name: "light", width: 1_000, height: 1_100, dark: false),
                            PageRenderHarness.Variant(name: "dark", width: 1_000, height: 1_100, dark: true)]

    func testHubAndEveryToolPageRender() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let model = PocketModel(startMonitoring: false)
        try PageRenderHarness.render(ToolsHubView(model: model), name: "tools-hub", into: directory, variants: variants)
        for tool in PocketTool.allCases {
            let files = try PageRenderHarness.render(ToolPage(tool: tool, navigation: model.navigation),
                                                     name: "tool-\(tool.renderName)", into: directory, variants: variants)
            XCTAssertEqual(files.count, variants.count, tool.rawValue)
        }
    }

    /// USB ve Thunderbolt with fixture hardware: nothing selected, then the Thunderbolt SSD selected with open
    /// files, at the side-by-side and the stacked width.
    func testUSBAndThunderboltInspectorRenders() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let fixture = PeripheralsRenderFixture()
        let model = fixture.model(defaults: temporaryDefaults())
        await model.reload()
        let sizes = [PageRenderHarness.Variant(name: "light", width: 1_000, height: 900, dark: false),
                     PageRenderHarness.Variant(name: "dark", width: 1_000, height: 900, dark: true),
                     PageRenderHarness.Variant(name: "narrow", width: 760, height: 1_300, dark: false)]
        try PageRenderHarness.render(PeripheralsView(model: model, observesHardware: false), name: "peripherals-empty",
                                     into: directory, variants: sizes)
        await model.select(.thunderboltDevice(uid: 0x036AC47D4D40D800))
        for _ in 0..<100 where model.impact.report == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(model.impact.report)
        try PageRenderHarness.render(PeripheralsView(model: model, observesHardware: false), name: "peripherals-selected",
                                     into: directory, variants: sizes)
    }
}

/// A Mac Studio with a Thunderbolt SSD holding open files, an LG display and an iPad, as the inspector sees it.
@MainActor
private struct PeripheralsRenderFixture {
    func model(defaults: UserDefaults) -> PeripheralsModel {
        let nodes: [CableRegistryNode] = [
            .init(id: 10, name: "PRO-G40", kind: .thunderbolt, thunderboltUID: 0x036AC47D4D40D800),
            .init(id: 11, parents: [10], name: "IOThunderboltPort@8"),
            .init(id: 12, name: "pci-bridge", thunderboltEntryID: 11),
            .init(id: 13, parents: [12], name: "WD_BLACK SN850XE 2000GB Media", kind: .media),
            .init(id: 20, name: "iPad", kind: .usb),
            .init(id: 30, name: "Ethernet", kind: .network, builtIn: true, bsdName: "en0")
        ]
        let inventory = CableInventory(nodes: nodes, connections: CableTopology.connections(in: nodes), endpoints: [
            .init(id: "disk:wd", name: "WD_BLACK SN850XE 2000GB", kind: .storage, registryIDs: [13],
                  detail: "/Volumes/Macintosh EXT", active: true),
            .init(id: "network:en0", name: "Ethernet", kind: .network, registryIDs: [30], detail: "en0", active: true, isDefault: true),
            .init(id: "display:lg", name: "LG ULTRAGEAR+", kind: .display, detail: "3440 × 1440", active: true)
        ])
        let users = [DiskUser(pid: 812, command: "Final Cut Pro", files: ["/Volumes/Macintosh EXT/Projects/Trailer.fcpbundle",
                                                                        "/Volumes/Macintosh EXT/Media/A001.mov"])]
        let impact = CableImpactModel(read: { inventory }, scan: { connection, inventory, extra, manual in
            CableImpactReport(connectionID: connection.id, capturedAt: .now,
                              affected: CableTopology.affected(connection: connection, inventory: inventory,
                                                               additionalConnections: extra, manualEndpoints: manual),
                              diskUsers: ["disk:wd": users], sessions: [:], issues: [])
        }, stillPresent: { _ in true }, registry: { .init(nodes: nodes, complete: true) })
        let ports = [
            ThunderboltPort(id: "1", receptacle: "1", speed: .init(gigabitsPerSecond: 40, isMaximum: true), devices: []),
            ThunderboltPort(id: "2", receptacle: "2", speed: .init(gigabitsPerSecond: 40, isMaximum: true), devices: []),
            ThunderboltPort(id: "3", receptacle: "3", speed: .init(gigabitsPerSecond: 40, isMaximum: false), devices: [
                ThunderboltDevice(id: "0x036AC47D4D40D800", name: "PRO-G40", vendor: "SanDisk Professional",
                                  speed: .init(gigabitsPerSecond: 40, isMaximum: false), depth: 0)
            ]),
            ThunderboltPort(id: "4", receptacle: "4", speed: .init(gigabitsPerSecond: 40, isMaximum: true), devices: [])
        ]
        let usb = [USBDevice(id: 20, parentID: nil, name: "iPad", vendor: "Apple Inc.", vendorID: 0x05AC, productID: 0x12AB,
                             linkSpeed: 480_000_000, powerMilliamps: 1_600, deviceClass: 0, interfaceClasses: [6])]
        return PeripheralsModel(readUSB: { usb }, readThunderbolt: { ports }, hardwareChanges: { AsyncStream { $0.finish() } },
                                impact: impact, defaults: defaults)
    }
}

private extension PocketTool {
    /// An ASCII file name: the raw values are Turkish titles.
    var renderName: String {
        String(describing: self)
    }
}
