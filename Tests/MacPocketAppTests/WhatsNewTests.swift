import MacPocketCore
import MacPocketTestSupport
import MacPocketUI
import SwiftUI
import XCTest
@testable import MacPocketApp

/// The launch after an update: what is stored, when the window opens, and how the card comes and goes.
@MainActor
final class WhatsNewModelTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = temporaryDefaults()
    }

    static func fixtureNotes() throws -> ReleaseNotes {
        try ReleaseNotes(data: Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../MacPocketCoreTests/Fixtures/ReleaseNotes/tr.json").standardizedFileURL))
    }

    private func launch(_ version: String, build: Int, now: Date = Date()) throws -> WhatsNewModel {
        WhatsNewModel(defaults: defaults, running: InstalledRelease(build: build, version: version), notes: try Self.fixtureNotes(), now: now)
    }

    func testAFreshInstallRecordsTheVersionAndShowsNothing() throws {
        let model = try launch("1.4.0", build: 140)
        XCTAssertFalse(model.takeLaunchWindow())
        XCTAssertNil(model.visibleCard())
        XCTAssertEqual(defaults.integer(forKey: WhatsNewModel.Key.lastSeenBuild), 140)
        XCTAssertEqual(defaults.string(forKey: WhatsNewModel.Key.lastSeenVersion), "1.4.0")
    }

    func testRestartingIntoAnUpdateOpensTheWindowOnceWithEverythingSinceTheLastVersion() throws {
        OnboardingRecord.markCompleted(defaults)
        _ = try launch("1.3.1", build: 131)
        WhatsNewModel.markRelaunchedByUpdate(in: defaults)
        let model = try launch("1.4.0", build: 140)
        XCTAssertTrue(model.takeLaunchWindow())
        XCTAssertFalse(model.takeLaunchWindow(), "once")
        XCTAssertEqual(model.releases.map(\.version), ["1.4.0", "1.3.2"])
        XCTAssertFalse(defaults.bool(forKey: WhatsNewModel.Key.relaunchedByUpdate), "the marker is used up")
        XCTAssertFalse(try launch("1.4.0", build: 140).takeLaunchWindow(), "the next launch of the same build")
    }

    func testARefusedQuitClearsTheRelaunchMarker() throws {
        OnboardingRecord.markCompleted(defaults)
        _ = try launch("1.3.1", build: 131)
        WhatsNewModel.markRelaunchedByUpdate(in: defaults)
        WhatsNewModel.clearRelaunchMarker(in: defaults)
        let model = try launch("1.4.0", build: 140)
        XCTAssertFalse(model.takeLaunchWindow(), "installed later on quit: a card, not a window")
        XCTAssertNotNil(model.visibleCard())
    }

    func testAnInstallOnQuitLeavesACardUntilItIsDismissed() throws {
        OnboardingRecord.markCompleted(defaults)
        _ = try launch("1.3.1", build: 131)
        let now = Date()
        let model = try launch("1.4.0", build: 140, now: now)
        XCTAssertFalse(model.takeLaunchWindow())
        XCTAssertEqual(model.visibleCard(now: now)?.since, "1.3.1")
        XCTAssertNotNil(try launch("1.4.0", build: 140, now: now).visibleCard(now: now), "kept across launches")
        model.dismissCard()
        XCTAssertNil(try launch("1.4.0", build: 140, now: now).visibleCard(now: now))
    }

    func testOpeningTheWindowFromTheCardRetiresTheCard() throws {
        OnboardingRecord.markCompleted(defaults)
        _ = try launch("1.3.1", build: 131)
        let model = try launch("1.4.0", build: 140)
        let card = try XCTUnwrap(model.visibleCard())
        model.prepareWindow(since: card.since)
        XCTAssertNil(model.visibleCard())
        XCTAssertEqual(model.releases.map(\.version), ["1.4.0", "1.3.2"])
        model.prepareWindow(since: nil)
        XCTAssertEqual(model.releases.map(\.version), ["1.4.0"], "from the menu: this release")
    }

    func testAnExpiredCardIsRemovedAtLaunch() throws {
        OnboardingRecord.markCompleted(defaults)
        _ = try launch("1.3.1", build: 131)
        let created = Date()
        _ = try launch("1.4.0", build: 140, now: created)
        _ = try launch("1.4.0", build: 140, now: created.addingTimeInterval(WhatsNewCard.lifetime + 1))
        XCTAssertNil(defaults.data(forKey: WhatsNewModel.Key.card))
    }

    func testOutsideAnAppBundleNothingIsStored() throws {
        let model = WhatsNewModel(defaults: defaults, running: nil, notes: try Self.fixtureNotes())
        XCTAssertNil(defaults.object(forKey: WhatsNewModel.Key.lastSeenBuild))
        XCTAssertFalse(model.takeLaunchWindow())
    }
}

final class WhatsNewLinkTests: XCTestCase {
    @MainActor
    func testCurrentAreasLinkAndRemovedOnesDoNot() {
        XCTAssertEqual(WhatsNewLink.destination(forArea: "Startup Items"), .catalog("startup-items"))
        XCTAssertEqual(WhatsNewLink.destination(forArea: "Stats Bar"), .page(.menuBar))
        XCTAssertEqual(WhatsNewLink.destination(forArea: "Clipboard history"), .catalog("clipboard"), "older lower-case labels")
        XCTAssertEqual(WhatsNewLink.destination(forArea: "Task Manager"), .taskManager)
        XCTAssertEqual(WhatsNewLink.destination(forArea: "Weather"), .catalog("weather"), "a Stats Bar module, not a removed tool")
        XCTAssertNil(WhatsNewLink.destination(forArea: "Settings"))
    }

    /// The release notes people read after an update: every area the last five versions name opens its page, or is
    /// on the list of areas that have no single place to open.
    func testEveryAreaOfTheRecentReleasesLinksSomewhere() throws {
        let unlinked: Set<String> = ["settings", "updates", "what's new"]
        let changelog = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CHANGELOG.md"), encoding: .utf8)
        let releases = changelog.components(separatedBy: "\n## ").dropFirst().filter { !$0.hasPrefix("Unreleased") }.prefix(5)
        let areas = Set(releases.flatMap { release in
            release.split(separator: "\n").compactMap { line -> String? in
                guard line.hasPrefix("- **"), let end = line.range(of: ":**") else { return nil }
                return String(line[line.index(line.startIndex, offsetBy: 4)..<end.lowerBound]).lowercased()
            }
        })
        let missing = areas.filter { WhatsNewLink.destination(forArea: $0) == nil && !unlinked.contains($0) }
        XCTAssertEqual(missing.sorted(), [])
    }

    /// New, improved, changed, removed and fixed are different things: each section gets its own heading, once,
    /// and none is folded away.
    func testEverySectionHasItsOwnHeading() {
        let headed = ReleaseNotes.SectionKind.whatsNewHeadings
        XCTAssertEqual(headed.count, Set(headed).count, "a section is headed twice")
        XCTAssertEqual(Set(headed), Set(ReleaseNotes.SectionKind.allCases))
        XCTAssertEqual(headed.last, .fixed, "fixes come last")
        let titles = ReleaseNotes.SectionKind.allCases.map { "\($0.whatsNewTitle)" }
        XCTAssertEqual(titles.count, Set(titles).count, "two sections share a heading")
    }

    /// Every catalog id the map uses must still route somewhere, or "Aç" would silently do nothing.
    @MainActor
    func testEveryCatalogLinkStillExists() {
        let ids = Set(HubTool.catalog.map(\.id))
        let areas = ["Everyday Tools", "Menu Bar Organizer", "Dock Previews", "File Shelf", "Command Bar", "Quick Actions",
                     "Maintenance", "Startup Items", "Power Schedule", "USB & Thunderbolt", "Hidden Settings", "App Freezer",
                     "Display Settings", "Screenshot", "Screen Recording", "Grab from Screen", "Volume Mixer", "Sound Output",
                     "Mouse", "Trackpad", "Display Brightness", "Close Protection", "Clipboard History", "Window Layout",
                     "Window Switcher", "Screen Cleaning", "Keep Awake", "Disk Cleaner", "Space Map", "Local Network", "Wi-Fi",
                     "Connection Diagnostics"]
        for area in areas {
            guard case .catalog(let id) = WhatsNewLink.destination(forArea: area) else { return XCTFail(area) }
            let routed = ids.contains(id) || NetworkTab(rawValue: id) != nil || DiskManagerTab(stored: id) != nil || id == "keep-awake"
            XCTAssertTrue(routed, "\(area) → \(id)")
        }
    }

    func testHelpOpensTheSiteInTheAppsLanguage() {
        XCTAssertEqual(PocketLinks.help(language: "tr").absoluteString, "https://macpocket.app/tr/")
        XCTAssertEqual(PocketLinks.help(language: "en").absoluteString, "https://macpocket.app/")
        XCTAssertEqual(PocketLinks.help(language: nil).absoluteString, "https://macpocket.app/")
    }

    func testTheChangelogLinkIsTheSitePageInTheAppsLanguage() {
        XCTAssertEqual(PocketLinks.changelog(language: "tr").absoluteString, "https://macpocket.app/tr/changelog/")
        XCTAssertEqual(PocketLinks.changelog(language: "en").absoluteString, "https://macpocket.app/changelog/")
        XCTAssertEqual(PocketLinks.changelog(language: nil).absoluteString, "https://macpocket.app/changelog/")
        XCTAssertEqual(PocketLinks.changelog(language: "de").absoluteString, "https://macpocket.app/changelog/",
                       "a language added later reads the English changelog")
    }

    func testAVersionLinksToItsEntryOnTheChangelogPage() {
        XCTAssertEqual(PocketLinks.changelog(version: "1.5.4", language: "en").absoluteString,
                       "https://macpocket.app/changelog/#v1-5-4")
        XCTAssertEqual(PocketLinks.changelog(version: "1.10.0", language: "tr").absoluteString,
                       "https://macpocket.app/tr/changelog/#v1-10-0")
    }
}

/// Images of the Yenilikler window with one and three versions (long Turkish text, collapsed fixes and earlier
/// versions), narrow and wide, light and dark, and of the Overview card. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor
final class WhatsNewRenderTests: XCTestCase {
    func testTheWindowAndTheCardRender() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let notes = try WhatsNewModelTests.fixtureNotes()
        let variants = [
            PageRenderHarness.Variant(name: "narrow", width: 480, height: 900, dark: false),
            PageRenderHarness.Variant(name: "wide", width: 640, height: 900, dark: false),
            PageRenderHarness.Variant(name: "narrow-dark", width: 480, height: 900, dark: true),
            PageRenderHarness.Variant(name: "wide-dark", width: 640, height: 900, dark: true),
        ]
        let window = { (releases: [ReleaseNotes.Release]) in
            WhatsNewView(releases: releases, open: { _ in })
                .environment(\.controlActiveState, .key)
                .tint(PocketTheme.accent)
        }
        try PageRenderHarness.render(window(notes.releases(after: "1.3.2", through: "1.4.0")), name: "whats-new-1", into: directory,
                                     variants: variants)
        try PageRenderHarness.render(window(notes.releases(after: "1.0.0", through: "1.4.0")), name: "whats-new-3", into: directory,
                                     variants: variants)
        try PageRenderHarness.render(window([]), name: "whats-new-empty", into: directory, variants: [variants[0]])
        let card = WhatsNewCard(since: "1.3.1", version: "1.4.0", createdAt: Date())
        try PageRenderHarness.render(WhatsNewOverviewCard(card: card, show: {}, dismiss: {}).padding(PocketSpacing.page)
            .environment(\.controlActiveState, .key).tint(PocketTheme.accent),
                                     name: "whats-new-card", into: directory,
                                     variants: [PageRenderHarness.Variant(name: "narrow", width: 720, height: 140, dark: false),
                                                PageRenderHarness.Variant(name: "wide-dark", width: 1_200, height: 140, dark: true)])
    }
}
