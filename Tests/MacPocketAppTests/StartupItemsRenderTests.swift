import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// Writes images of Başlangıç Öğeleri in its states (items, unreadable files, unknown state, nothing found), light
/// and dark, for review. Opt-in (`MACPOCKET_RENDER_DIR`). The data is fixed; nothing on the Mac is read or changed.
@MainActor
final class StartupItemsRenderTests: XCTestCase {
    private let variants = [PageRenderHarness.Variant(name: "light", width: 1_000, height: 1_100, dark: false),
                            PageRenderHarness.Variant(name: "dark", width: 1_000, height: 1_100, dark: true)]

    func testStartupItemsStatesRender() throws {
        let directory = try PageRenderHarness.outputDirectory()
        PageRenderHarness.withPlainChrome(self)
        let full = StartupItems.Snapshot(items: Self.items, unreadable: Self.unreadable, stateKnown: true)
        let unknown = StartupItems.Snapshot(items: Array(Self.items.prefix(2)), unreadable: [], stateKnown: false)
        let empty = StartupItems.Snapshot(items: [], unreadable: [], stateKnown: true)
        for (name, snapshot) in [("full", full), ("unknown-state", unknown), ("empty", empty)] {
            try PageRenderHarness.render(StartupItemsView(model: StartupItemsModel(snapshot: snapshot, loader: { snapshot })),
                                         name: "startup-items-\(name)", into: directory, variants: variants)
        }
    }

    private static func item(_ label: String, _ path: String, scope: StartupScope, kind: StartupClass, program: String?, script: String? = nil,
                             owner: StartupOwner?, runsAtLoad: Bool = false, keepsAlive: Bool = false, state: StartupState = .enabled) -> StartupItem {
        StartupItem(label: label, plistURL: URL(fileURLWithPath: path), scope: scope, kind: kind, program: program, script: script, owner: owner,
                    runsAtLoad: runsAtLoad, keepsAlive: keepsAlive, state: state)
    }

    private static let items: [StartupItem] = [
        item("com.dogancan.wakewatch", "/Users/u/Library/LaunchAgents/com.dogancan.wakewatch.plist", scope: .userAgent, kind: .direct,
             program: "/bin/zsh", script: "/Users/u/wakewatch/wakewatch.sh", owner: nil, runsAtLoad: true),
        item("com.google.GoogleUpdater.wake", "/Users/u/Library/LaunchAgents/com.google.GoogleUpdater.wake.plist", scope: .userAgent,
             kind: .direct, program: "/Users/u/Library/Application Support/Google/GoogleUpdater/Current/GoogleUpdater.app/Contents/MacOS/GoogleUpdater",
             owner: StartupOwner(name: "Safari", bundleURL: URL(fileURLWithPath: "/Applications/Safari.app")), state: .notAllowed),
        item("org.openvpn.client", "/Library/LaunchDaemons/org.openvpn.client.plist", scope: .globalDaemon, kind: .systemManaged,
             program: "/Library/Frameworks/OpenVPNConnect.framework/Versions/Current/usr/sbin/ovpnagent", owner: nil,
             runsAtLoad: true, keepsAlive: true),
        item("org.openvpn.helper", "/Library/LaunchDaemons/org.openvpn.helper.plist", scope: .globalDaemon, kind: .systemManaged,
             program: "/Library/Frameworks/OVPNHelper.framework/Versions/Current/usr/sbin/ovpnhelper", owner: nil,
             runsAtLoad: true, keepsAlive: true, state: .disabled),
    ]

    private static let unreadable: [UnreadableStartupFile] = [
        UnreadableStartupFile(url: URL(fileURLWithPath: "/Users/u/Library/LaunchAgents/com.google.keystone.agent.plist"), scope: .userAgent,
                              problem: .missingLabel),
        UnreadableStartupFile(url: URL(fileURLWithPath: "/Library/LaunchDaemons/com.vendor.root-only.plist"), scope: .globalDaemon,
                              problem: .unreadable),
    ]
}
