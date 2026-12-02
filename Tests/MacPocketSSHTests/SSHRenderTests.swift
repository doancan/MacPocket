import AppKit
import SSHConfigKit
import SwiftUI
import XCTest
@testable import MacPocketSSH

/// Writes light and dark images of the SSH surfaces this branch added or changed (toolbar status, permission
/// banner, import review, restore report, backup/restore settings, onboarding), so they can be reviewed without
/// a running window. Opt-in like the app's PageRenderHarness: set `MACPOCKET_RENDER_DIR=<dir>`.
/// Temporary homes only; no real ~/.ssh is read.
@MainActor
final class SSHRenderTests: XCTestCase {
    private struct Variant {
        let name: String
        let dark: Bool
    }

    private let variants = [Variant(name: "light", dark: false), Variant(name: "dark", dark: true)]

    private func outputDirectory() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["MACPOCKET_RENDER_DIR"] else {
            throw XCTSkip("Set MACPOCKET_RENDER_DIR to write page images.")
        }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func render<Content: View>(_ content: Content, name: String, width: CGFloat, height: CGFloat, into directory: URL) throws {
        for variant in variants {
            let host = NSHostingView(rootView: content
                .frame(width: width, height: height, alignment: .topLeading)
                .background(Color(nsColor: .windowBackgroundColor)))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled],
                                  backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: variant.dark ? .darkAqua : .aqua)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: directory.appendingPathComponent("ssh-\(name)-\(variant.name).png"))
        }
    }

    func testRenderSurfaces() async throws {
        let directory = try outputDirectory()
        // Liquid Glass does not draw into an offscreen bitmap: render the plain style (as PageRenderHarness does).
        let glassKey = "MacPocket.liquidGlass"
        let previous = UserDefaults.standard.object(forKey: glassKey)
        UserDefaults.standard.set(false, forKey: glassKey)
        addTeardownBlock {
            if let previous { UserDefaults.standard.set(previous, forKey: glassKey) } else { UserDefaults.standard.removeObject(forKey: glassKey) }
        }
        let tmp = try TempDir()
        let model = makeTestModel(tmp, config: "Host web\n  HostName 192.0.2.10\nHost *\n  ServerAliveInterval 30\n")

        // Toolbar status: test counts plus unsaved changes.
        await model.test(alias: "web")
        try model.store.apply { try $0.addHost(HostDraft(patterns: ["db"], directives: [])) }
        try render(ToolbarStatusView(model: model, review: {}, discard: {}).padding(12), name: "toolbar-status",
                   width: 420, height: 60, into: directory)

        // Permission banner.
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: tmp.url.appending(path: ".ssh/config").path)
        model.refreshPermissions()
        try render(BannerStack(model: model, showExternalDiff: .constant(false)), name: "permission-banner",
                   width: 760, height: 120, into: directory)

        // Import review with known_hosts conflicts, then the restore report.
        try tmp.file("backup/config", "Host app\n  HostName 192.0.2.30\n")
        try tmp.file("backup/known_hosts", "a.example ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPfUPYg1znbIXwm8qtmbk2fUgbpCS0X0aPBTqX90D7ND\n")
        await model.beginImport(from: tmp.url.appending(path: "backup"))
        let plan = try XCTUnwrap(model.importPlan)
        try render(ImportSheet(model: model, plan: plan), name: "import-review", width: 580, height: 620, into: directory)
        model.restoreReport = RestoreReport(
            keys: [RestoreReport.Key(name: "id_ed25519", url: tmp.url.appending(path: ".ssh/id_ed25519"), status: .matches),
                   RestoreReport.Key(name: "id_work", url: tmp.url.appending(path: ".ssh/id_work"), status: .needsPassphrase)],
            aliases: ["app", "web"],
            hostChecks: [HostCheck(alias: "app", outcome: .valid), HostCheck(alias: "web", outcome: .invalid(message: "line 3: Bad configuration option: bogus"))],
            configReplaced: false, knownHostsAdded: 12, isChecking: false)
        try render(ImportSheet(model: model, plan: plan), name: "restore-report", width: 580, height: 620, into: directory)
        model.finishImport()

        try render(SettingsView(model: model), name: "settings", width: 640, height: 900, into: directory)

        let fresh = try TempDir()
        let freshModel = makeTestModel(fresh)
        try render(OnboardingView(model: freshModel).padding(24), name: "onboarding", width: 640, height: 420, into: directory)
    }
}
