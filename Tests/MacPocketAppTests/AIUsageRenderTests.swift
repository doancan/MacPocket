import MacPocketAIUsage
import MacPocketTestSupport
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
        let directory = try PageRenderHarness.outputDirectory()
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
                                         into: directory, variants: variants(680, 900))
        }
        try PageRenderHarness.render(AIUsageAddAccountSheet(service: service, provider: .glm), name: "add-glm", into: directory,
                                     variants: variants(600, 520))
        try PageRenderHarness.render(AIUsageFloatingView(service: service), name: "floating-vertical", into: directory,
                                     variants: variants(96, 680))
    }
}

private struct MemoryKeys: AIUsageSecrets {
    func save(_ key: String, for reference: UUID) throws {}
    func read(_ reference: UUID) throws -> String { throw TokenReaderError.notFound }
    func delete(_ reference: UUID) {}
}
