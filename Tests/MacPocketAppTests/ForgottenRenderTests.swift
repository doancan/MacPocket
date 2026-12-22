import MacPocketUI
import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore
@testable import MacPocketProcesses
import MacPocketTestSupport

/// Images of the guard's surfaces with fixture findings, light and dark. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor
final class ForgottenRenderTests: XCTestCase {
    private func populatedService() async -> ForgottenGuardService {
        let world = ForgottenFakeWorld()
        let clock = ForgottenFakeClock()
        clock.now = Date(timeIntervalSince1970: 1_800_000_000)
        let started = UInt64(clock.now.timeIntervalSince1970) - 6 * 86_400 - 5 * 3_600
        world.add(1, parent: 0, path: "/sbin/launchd", uid: 0)
        world.add(700, parent: 1, path: "/x/RuntimeRoot/usr/libexec/playwright-runner", cpu: 0, start: started)
        world.add(500, parent: 1, path: "/Users/me/Library/Caches/ms-playwright/chromium_headless_shell-1200/chrome-mac/chrome-headless-shell",
                  cpu: 93, start: started + 86_000)
        world.add(300, parent: 1, path: "/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal")
        world.add(302, parent: 300, path: "/bin/zsh")
        world.add(600, parent: 302, path: "/opt/homebrew/bin/node", cpu: 41, start: UInt64(clock.now.timeIntervalSince1970) - 3 * 3_600)
        // A build Claude Code started in a Ghostty tab nobody has typed in for two hours.
        world.add(400, parent: 1, path: "/Applications/Ghostty.app/Contents/MacOS/ghostty")
        world.add(402, parent: 400, path: "/bin/zsh")
        world.add(410, parent: 402, path: "/opt/homebrew/bin/claude", cpu: 2)
        world.add(411, parent: 410, path: "/bin/zsh")
        world.add(412, parent: 411, path: "/usr/bin/swift-build", cpu: 12, start: UInt64(clock.now.timeIntervalSince1970) - 2_400)
        for pid: Int32 in 413...420 {
            world.add(pid, parent: 412, path: "/usr/bin/swift-frontend", cpu: 45, start: UInt64(clock.now.timeIntervalSince1970) - 600)
        }
        let sampler = ForgottenFakeSampler(world: world, clock: clock)
        sampler.apps = [300: "Terminal", 400: "Ghostty"]
        sampler.terminals = [402: 3, 410: 3]
        sampler.terminalInput = [3: clock.now - 2 * 3_600]
        let defaults = temporaryDefaults()
        var settings = ForgottenGuardSettings()
        settings.sustainedMinutes = 5
        settings.policies[.headlessBrowser] = .auto
        settings.exemptions = [ForgottenExemption(target: .executablePath("/opt/homebrew/bin/ollama"), label: "ollama", addedAt: clock.now)]
        settings.save(to: defaults)
        let service = ForgottenGuardService(sampler: sampler, notifier: ForgottenFakeNotifier(), defaults: defaults, interval: 60,
                                            now: { clock.now }, showInMainWindow: {})
        for _ in 0..<5 {
            await service.tick()
            clock.advance(60)
        }
        return service
    }

    func testSurfacesRender() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let service = await populatedService()
        XCTAssertEqual(service.findings.count, 3)
        let build = try XCTUnwrap(service.findings.first { $0.supervisor == "claude" })
        XCTAssertEqual(ForgottenText.displayTitle(build), "swift-frontend")
        let explanation = ForgottenText.stopExplanation(build)
        XCTAssertTrue(explanation.contains("9") && explanation.contains("swift-frontend ×8, swift-build."), explanation)
        let variants = [PageRenderHarness.Variant(name: "light", width: 900, height: 420, dark: false),
                        PageRenderHarness.Variant(name: "dark", width: 900, height: 420, dark: true)]
        try PageRenderHarness.render(VStack(alignment: .leading, spacing: PocketSpacing.l) {
            ForgottenFindingsSection(service: service)
            ForgottenOverviewCard(service: service, open: {})
            ForgottenPanelRow(service: service, open: {}).frame(width: PocketMenuBarView.width - 16)
        }.padding(PocketSpacing.page), name: "forgotten-surfaces", into: directory, variants: variants)

        let settingsVariants = [PageRenderHarness.Variant(name: "light", width: 640, height: 1_500, dark: false),
                                PageRenderHarness.Variant(name: "dark", width: 640, height: 1_500, dark: true)]
        try PageRenderHarness.render(Form { ForgottenSettingsSections(service: service, host: .app) }.formStyle(.grouped),
                                     name: "forgotten-settings", into: directory, variants: settingsVariants)
    }

    func testPausedSectionRenders() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let service = await populatedService()
        service.pause(.oneHour)
        XCTAssertTrue(service.findings.isEmpty)
        let variants = [PageRenderHarness.Variant(name: "light", width: 900, height: 120, dark: false),
                        PageRenderHarness.Variant(name: "dark", width: 900, height: 120, dark: true)]
        try PageRenderHarness.render(ForgottenFindingsSection(service: service).padding(PocketSpacing.page),
                                     name: "forgotten-paused", into: directory, variants: variants)
    }
}
