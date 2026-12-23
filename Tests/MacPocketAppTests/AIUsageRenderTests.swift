import MacPocketAIUsage
import MacPocketTestSupport
import MacPocketUI
import SwiftUI
import UsageCore
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// Draws the AI usage surfaces (panel tab, window pages, add sheet, floating panel) from made-up readings at 1x, in
/// light and dark, for review without opening the app. Opt-in: `MACPOCKET_RENDER_DIR=<dir>`.
@MainActor
final class AIUsageRenderTests: XCTestCase {
    func testRenderSurfaces() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let now = Date()
        func limit(_ id: String, _ used: Double, resetsIn: TimeInterval?) -> UsageLimit {
            UsageLimit(id: id, label: id, percentUsed: used, resetsAt: resetsIn.map { now.addingTimeInterval($0) }, severity: .normal)
        }
        let personal = AIUsageAccount(name: "Personal", source: .claudeProfile(directory: "/tmp/r/personal", service: nil))
        let work = AIUsageAccount(name: "Work", source: .claudeProfile(directory: "/tmp/r/work", service: nil))
        let dev = AIUsageAccount(name: "Codex", source: .codexFile(path: "/tmp/r/codex/auth.json"))
        let glmID = UUID()  // A keyed account's reference is its own identifier.
        let glm = AIUsageAccount(id: glmID, name: "GLM", source: .zaiKey(reference: glmID, region: .global))
        let idle = AIUsageAccount(name: "Claude (t2)", source: .claudeProfile(directory: "/tmp/r/t2", service: nil))
        let service = AIUsageService(defaults: temporaryDefaults(), cacheURL: nil,
                                     secrets: MemoryKeys())
        var settings = AIUsageSettings()
        settings.accounts = [personal, work, dev, glm, idle]
        service.setSettings(settings)
        func board(_ provider: ProviderID, _ limits: [UsageLimit], status: FetchStatus = .ok, age: TimeInterval = 90) -> UsageBoard {
            UsageBoard(snapshots: [UsageSnapshot(provider: provider, fetchedAt: now.addingTimeInterval(-age), limits: limits, status: status)])
        }
        service.setFixtureBoards([
            personal.id: board(.claude, [limit("session", 72, resetsIn: 2 * 3_600 + 14 * 60), limit("weekly_all", 41, resetsIn: 3 * 86_400)]),
            work.id: board(.claude, [limit("session", 91, resetsIn: 40 * 60), limit("weekly_all", 63, resetsIn: 5 * 86_400),
                                     limit("weekly_scoped#Opus", 20, resetsIn: 5 * 86_400)]),
            dev.id: board(.openai, [limit("session", 18, resetsIn: 4 * 3_600), limit("weekly_all", 9, resetsIn: 6 * 86_400)]),
            glm.id: board(.zai, [limit("session", 37, resetsIn: 3 * 3_600), limit("weekly_all", 12, resetsIn: 4 * 86_400),
                                 limit("tools_monthly", 5, resetsIn: 20 * 86_400)]),
            idle.id: board(.claude, [limit("session", 30, resetsIn: -3_600), limit("weekly_all", 22, resetsIn: 2 * 86_400)],
                           status: .stale(reason: "Couldn't renew — open Claude Code"), age: 3 * 3_600),
        ])
        func variants(_ width: CGFloat, _ height: CGFloat) -> [PageRenderHarness.Variant] {
            [false, true].map { PageRenderHarness.Variant(name: $0 ? "dark" : "light", width: width, height: height, dark: $0, scale: 1) }
        }
        try PageRenderHarness.render(AIUsageDetailView(service: service).padding(PocketSpacing.m)
            .background(MenuBarPlatter.background).environment(\.locale, Locale(identifier: "tr_TR")), name: "popover", into: directory, variants: variants(368, 760))
        for page in AIUsageWorkspacePage.allCases {
            try PageRenderHarness.render(AIUsageSettingsView(service: service, page: page).environment(\.locale, Locale(identifier: "tr_TR")), name: "window-\(page.rawValue)",
                                         into: directory, variants: variants(680, page == .overview ? 1_500 : 900))
        }
        try renderStates(into: directory, now: now, variants: variants(680, 1_300))
        try PageRenderHarness.render(Form { Section { AIUsageNotificationsDeniedRow() } }.formStyle(.grouped)
            .environment(\.locale, Locale(identifier: "tr_TR")), name: "notifications-denied", into: directory, variants: variants(680, 120))
        try PageRenderHarness.render(AIUsageAddAccountSheet(service: service, provider: .glm), name: "add-glm", into: directory,
                                     variants: variants(600, 520))
        try PageRenderHarness.render(AIUsageFloatingView(service: service), name: "floating-vertical", into: directory,
                                     variants: variants(96, 680))
    }
}

extension AIUsageRenderTests {
    /// The menu bar item on the Stats Bar preview's light and dark bar: discovered profiles, a warning, a stale
    /// reading and more accounts than fit.
    func testRenderMenuBarItem() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        let now = Date()
        func claude(_ name: String) -> AIUsageAccount { AIUsageAccount(name: name, source: .claudeProfile(directory: "/tmp/m/" + name, service: nil)) }
        let accounts = [claude("Claude"), claude("Claude (t)"), claude("Claude (t1)"), claude("Claude (t2)")]
        let service = AIUsageService(defaults: temporaryDefaults(), cacheURL: nil, secrets: MemoryKeys())
        var settings = AIUsageSettings()
        settings.accounts = accounts
        service.setSettings(settings)
        let readings: [(Double, FetchStatus)] = [(20, .ok), (72, .ok), (91, .stale(reason: "network")), (10, .ok)]
        service.setFixtureBoards(Dictionary(uniqueKeysWithValues: zip(accounts, readings).map { account, reading in
            let limit = UsageLimit(id: "session", label: "session", percentUsed: reading.0, resetsAt: now.addingTimeInterval(3_600), severity: .normal)
            return (account.id, UsageBoard(snapshots: [UsageSnapshot(provider: .claude, fetchedAt: now, limits: [limit], status: reading.1)]))
        }))
        var item = MenuBarModuleSettings.defaults(for: .aiUsage)
        item.colorMode = .thresholds
        for dark in [false, true] {
            let surface = MenuBarSurface(dark: dark)
            let image = try XCTUnwrap(AIUsageMenuBarImage.make(service: service, settings: item, dark: dark))
            let bar = ZStack {
                LinearGradient(colors: surface.wallpaper, startPoint: .topLeading, endPoint: .bottomTrailing)
                surface.barFill
                Image(nsImage: surface.flatten(image))
            }
            try PageRenderHarness.render(bar, name: "menubar-item", into: directory,
                                         variants: [PageRenderHarness.Variant(name: dark ? "dark" : "light", width: image.size.width + 24,
                                                                              height: 30, dark: dark, scale: 1)])
        }
    }

    /// Every state an account can be in that is not a current reading.
    private func renderStates(into directory: URL, now: Date, variants: [PageRenderHarness.Variant]) throws {
        let service = AIUsageService(defaults: temporaryDefaults(), cacheURL: nil, secrets: MemoryKeys())
        func claude(_ name: String) -> AIUsageAccount { AIUsageAccount(name: name, source: .claudeProfile(directory: "/tmp/r/" + name, service: nil)) }
        let waiting = claude("Yeni"), signedOut = claude("Çıkış"), limited = claude("Sınırda"), routed = claude("Yönlendirilmiş")
        let glmID = UUID()
        let rejected = AIUsageAccount(id: glmID, name: "GLM", source: .zaiKey(reference: glmID, region: .china))
        let empty = AIUsageAccount(name: "Grok", source: .grokFile(path: "/tmp/r/grok/auth.json"))
        var settings = AIUsageSettings()
        settings.accounts = [waiting, signedOut, limited, routed, rejected, empty]
        service.setSettings(settings)
        func board(_ provider: ProviderID, _ status: FetchStatus) -> UsageBoard {
            UsageBoard(snapshots: [UsageSnapshot(provider: provider, fetchedAt: now.addingTimeInterval(-600), limits: [], status: status)])
        }
        service.setFixtureBoards([
            signedOut.id: board(.claude, .needsSignIn),
            limited.id: board(.claude, .rateLimited(until: now.addingTimeInterval(600), wait: 600)),
            routed.id: board(.claude, .error(message: "Claude Code is routed to Z.ai")),
            rejected.id: board(.zai, .needsSignIn),
            empty.id: board(.xai, .ok),
        ])
        try PageRenderHarness.render(AIUsageSettingsView(service: service, page: .overview), name: "window-states", into: directory,
                                     variants: variants)
    }
}

private struct MemoryKeys: AIUsageSecrets {
    func save(_ key: String, for reference: UUID) throws {}
    func read(_ reference: UUID) throws -> String { throw TokenReaderError.notFound }
    func delete(_ reference: UUID) {}
}

extension AIUsageRenderTests {
    /// The limit placement surfaces: the popover's customize mode, the popover and the overview with limits taken
    /// off, the page's Hidden Limits and the floating panel, with an Antigravity account's model groups.
    func testRenderLimitCustomization() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let now = Date()
        func limit(_ id: String, _ used: Double, label: String = "", resetsIn: TimeInterval = 3 * 3_600) -> UsageLimit {
            UsageLimit(id: id, label: label, percentUsed: used, resetsAt: now.addingTimeInterval(resetsIn), severity: .normal)
        }
        let work = AIUsageAccount(name: "Work", source: .claudeProfile(directory: "/tmp/c/work", service: nil))
        let codex = AIUsageAccount(name: "Codex", source: .codexFile(path: "/tmp/c/codex/auth.json"))
        let antigravity = AIUsageAccount(name: "Antigravity", source: .antigravityKeychain)
        let service = AIUsageService(defaults: temporaryDefaults(), cacheURL: nil, secrets: MemoryKeys())
        var settings = AIUsageSettings()
        settings.accounts = [work, codex, antigravity]
        let fable = limit("weekly_scoped#Fable", 64, resetsIn: 4 * 86_400)
        let gpt5h = limit("antigravity_5h#3p-5h", 10, label: "Claude and GPT models")
        let gptWeekly = limit("antigravity_weekly#3p-weekly", 30, label: "Claude and GPT models", resetsIn: 5 * 86_400)
        settings = settings.placing(fable, of: work.id, menuBar: false, panel: false)
            .placing(gpt5h, of: antigravity.id, menuBar: false, panel: false)
            .placing(gptWeekly, of: antigravity.id, menuBar: false, panel: false)
            .placing(limit("weekly_scoped#Opus", 0, label: "Weekly (Opus)"), of: work.id, menuBar: false, panel: false)
            .pinning(limit("weekly_all", 0), of: codex.id)
        service.setSettings(settings)
        func board(_ provider: ProviderID, _ limits: [UsageLimit]) -> UsageBoard {
            UsageBoard(snapshots: [UsageSnapshot(provider: provider, fetchedAt: now.addingTimeInterval(-120), limits: limits, status: .ok)])
        }
        service.setFixtureBoards([
            work.id: board(.claude, [limit("session", 72), limit("weekly_all", 41, resetsIn: 3 * 86_400), fable]),
            codex.id: board(.openai, [limit("session", 18), limit("weekly_all", 9, resetsIn: 6 * 86_400)]),
            antigravity.id: board(.antigravity, [limit("antigravity_5h#gemini-5h", 25, label: "Gemini models"),
                                                 limit("antigravity_weekly#gemini-weekly", 40, label: "Gemini models", resetsIn: 5 * 86_400),
                                                 gpt5h, gptWeekly]),
        ])
        func variants(_ width: CGFloat, _ height: CGFloat) -> [PageRenderHarness.Variant] {
            [false, true].map { PageRenderHarness.Variant(name: $0 ? "dark" : "light", width: width, height: height, dark: $0, scale: 1) }
        }
        let turkish = Locale(identifier: "tr_TR")
        try PageRenderHarness.render(AIUsageDetailView(service: service, customizing: true).padding(PocketSpacing.m)
            .background(MenuBarPlatter.background).environment(\.locale, turkish), name: "popover-customize", into: directory,
            variants: variants(368, 760))
        try PageRenderHarness.render(AIUsageDetailView(service: service).padding(PocketSpacing.m)
            .background(MenuBarPlatter.background).environment(\.locale, turkish), name: "popover-placed", into: directory,
            variants: variants(368, 760))
        try PageRenderHarness.render(AIUsageSettingsView(service: service, page: .overview).environment(\.locale, turkish),
                                     name: "window-overview-hidden", into: directory, variants: variants(680, 1_300))
        try PageRenderHarness.render(ScrollView { AIUsageLimitCustomizeList(service: service).padding(24) }
            .frame(width: 520).background(Color(nsColor: .windowBackgroundColor)).environment(\.locale, turkish),
                                     name: "customize-sheet", into: directory, variants: variants(520, 760))
        try PageRenderHarness.render(AIUsageFloatingView(service: service), name: "floating-placed", into: directory,
                                     variants: variants(96, 520))
        XCTAssertEqual(service.menuBarReading.lines.first?.contains(AIUsageService.percent(91)), true, "Codex shows its pinned weekly limit")
    }
}
