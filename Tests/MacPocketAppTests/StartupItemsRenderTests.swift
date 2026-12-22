import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// Writes images of Başlangıç Öğeleri in its states (items with leftovers and unreadable files, unknown state,
/// nothing found), light and dark, for review. Opt-in (`MACPOCKET_RENDER_DIR`). The data is fixed and the user's
/// agents live in a temporary home; nothing on the Mac is read or changed.
@MainActor
final class StartupItemsRenderTests: XCTestCase {
    private let variants = [PageRenderHarness.Variant(name: "light", width: 1_000, height: 1_300, dark: false),
                            PageRenderHarness.Variant(name: "dark", width: 1_000, height: 1_300, dark: true),
                            PageRenderHarness.Variant(name: "narrow", width: 720, height: 1_300, dark: false)]

    func testStartupItemsStatesRender() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("MacPocket-startup-render-" + UUID().uuidString)
        let agents = home.appendingPathComponent("Library/LaunchAgents")
        try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        func agent(_ name: String) throws -> URL {
            let url = agents.appendingPathComponent(name)
            try Data("<plist/>".utf8).write(to: url)
            return url
        }
        let actions = StartupItemActions(home: home, uid: 501, execute: { _, _, _ in .init(status: 0, output: "", errorOutput: "") },
                                         trash: { _ in [] })
        let items = try Self.items(wakewatch: agent("com.dogancan.wakewatch.plist"), updater: agent("com.google.GoogleUpdater.wake.plist"),
                                   old: agent("com.example.old-sync.plist"))
        let unreadable = [UnreadableStartupFile(url: try agent("com.google.keystone.agent.plist"), scope: .userAgent, problem: .missingLabel),
                          UnreadableStartupFile(url: URL(fileURLWithPath: "/Library/LaunchDaemons/com.vendor.root-only.plist"),
                                                scope: .globalDaemon, problem: .unreadable)]
        let states: [(String, StartupItems.Snapshot)] = [
            ("full", .init(items: items, unreadable: unreadable, stateKnown: true)),
            ("unknown-state", .init(items: items.filter { $0.kind == .appManaged }, unreadable: [], stateKnown: false)),
            ("empty", .init(items: [], unreadable: [], stateKnown: true)),
        ]
        for (name, snapshot) in states {
            try PageRenderHarness.render(StartupItemsView(model: StartupItemsModel(snapshot: snapshot, actions: actions, loader: { snapshot })),
                                         name: "startup-items-\(name)", into: directory, variants: variants)
        }
    }

    private static func item(_ label: String, _ url: URL, scope: StartupScope, kind: StartupClass, program: String?, script: String? = nil,
                             owner: StartupOwner? = nil, runsAtLoad: Bool = false, keepsAlive: Bool = false, state: StartupState = .enabled,
                             leftover: Bool = false, signer: ProgramSigner? = nil) -> StartupItem {
        var item = StartupItem(label: label, plistURL: url, scope: scope, kind: kind, program: program, script: script, owner: owner,
                               runsAtLoad: runsAtLoad, keepsAlive: keepsAlive, state: state, isLeftover: leftover)
        item.signer = signer ?? (script != nil ? .script : nil)
        return item
    }

    private static func items(wakewatch: URL, updater: URL, old: URL) -> [StartupItem] {
        let safari = StartupOwner(name: "Safari", bundleURL: URL(fileURLWithPath: "/Applications/Safari.app"))
        let notes = StartupOwner(name: "Notes", bundleURL: URL(fileURLWithPath: "/System/Applications/Notes.app"))
        return [
            item("com.dogancan.wakewatch", wakewatch, scope: .userAgent, kind: .direct, program: "/bin/zsh",
                 script: "/Users/u/wakewatch/wakewatch.sh", runsAtLoad: true),
            item("com.google.GoogleUpdater.wake", updater, scope: .userAgent, kind: .direct, program: "/Users/u/GoogleUpdater.app/Contents/MacOS/GoogleUpdater",
                 owner: safari, state: .disabled, signer: .developerID(team: "Google LLC")),
            item("com.example.old-sync", old, scope: .userAgent, kind: .direct, program: "/Applications/Old Sync.app/Contents/MacOS/sync",
                 owner: StartupOwner(name: "Old Sync", bundleURL: URL(fileURLWithPath: "/Applications/Old Sync.app")), runsAtLoad: true, leftover: true),
            item("com.docker.helper", URL(fileURLWithPath: "/Applications/Docker.app/Contents/Library/LoginItems/DockerHelper.app"),
                 scope: .appLoginItem, kind: .appManaged, program: "/Applications/Docker.app/Contents/Library/LoginItems/DockerHelper.app/Contents/MacOS/DockerHelper",
                 owner: safari, runsAtLoad: true, signer: .developerID(team: "Docker Inc")),
            item("com.google.gemini.backupmanager", URL(fileURLWithPath: "/Applications/Gemini.app/Contents/Library/LaunchDaemons/backup.plist"),
                 scope: .appDaemon, kind: .appManaged, program: "/Applications/Gemini.app/Contents/XPCServices/backup.xpc/Contents/MacOS/backup",
                 owner: notes, keepsAlive: true, state: .notLoaded, signer: .appStore),
            item("org.openvpn.client", URL(fileURLWithPath: "/Library/LaunchDaemons/org.openvpn.client.plist"), scope: .globalDaemon,
                 kind: .systemManaged, program: "/Library/Frameworks/OpenVPNConnect.framework/Versions/Current/usr/sbin/ovpnagent",
                 runsAtLoad: true, keepsAlive: true, leftover: true),
            item("org.example.daemon", URL(fileURLWithPath: "/Library/LaunchDaemons/org.example.daemon.plist"), scope: .globalDaemon,
                 kind: .systemManaged, program: "/usr/local/sbin/exampled", runsAtLoad: true, state: .disabled, signer: .adHoc),
        ]
    }
}
