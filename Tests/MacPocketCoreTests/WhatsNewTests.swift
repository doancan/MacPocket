import Foundation
import XCTest
@testable import MacPocketCore

/// The bundled release notes (the shape `build-changelog.py --release-notes` writes) and when the launch after an
/// update shows them.
final class ReleaseNotesTests: XCTestCase {
    private func fixture() throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/ReleaseNotes/tr.json"))
    }

    func testTheGeneratedFileDecodesNewestFirstWithTurkishAreasAndEnglishKeys() throws {
        let notes = try ReleaseNotes(data: fixture())
        XCTAssertEqual(notes.releases.map(\.version), ["1.4.0", "1.3.2", "1.3.1"])
        let latest = try XCTUnwrap(notes.releases.first)
        XCTAssertEqual(latest.date, "2027-01-12")
        XCTAssertEqual(latest.sections.map(\.kind), [.security, .features, .improved, .changed, .fixed, .removed])
        let first = try XCTUnwrap(latest.items([.features]).first)
        XCTAssertEqual(first.area, "Başlangıç Öğeleri")
        XCTAssertEqual(first.areaKey, "Startup Items")
        XCTAssertTrue(first.text.contains("Çöp Sepeti’ne"))
    }

    func testASectionKindThisVersionDoesNotKnowIsSkipped() throws {
        let notes = try ReleaseNotes(data: fixture())
        XCTAssertEqual(notes.releases.last?.sections.map(\.kind), [.features])
    }

    func testAnotherSchemaIsRefused() {
        let data = Data(#"{"schema": 2, "releases": []}"#.utf8)
        XCTAssertThrowsError(try ReleaseNotes(data: data)) { error in
            XCTAssertEqual(error as? ReleaseNotes.DecodingFailure, .unsupportedSchema(2))
        }
    }

    func testABrokenFileThrows() {
        XCTAssertThrowsError(try ReleaseNotes(data: Data("{".utf8)))
        XCTAssertThrowsError(try ReleaseNotes(data: Data(#"{"schema": 1}"#.utf8)))
    }

    func testFixesOnlyReleases() throws {
        let notes = try ReleaseNotes(data: fixture())
        XCTAssertEqual(notes.releases.map(\.isFixesOnly), [false, true, false])
    }

    func testItemsGroupByAreaInTheOrderTheyFirstAppear() {
        let items = [
            ReleaseNotes.Item(area: "Geliştirici", areaKey: "Developer", text: "a"),
            ReleaseNotes.Item(area: "Ağ", areaKey: "Network", text: "b"),
            ReleaseNotes.Item(area: "Geliştirici", areaKey: "Developer", text: "c"),
        ]
        let groups = ReleaseNotes.groupedByArea(items)
        XCTAssertEqual(groups.map(\.areaKey), ["Developer", "Network"])
        XCTAssertEqual(groups.map(\.area), ["Geliştirici", "Ağ"])
        XCTAssertEqual(groups.map(\.texts), [["a", "c"], ["b"]])
        XCTAssertEqual(ReleaseNotes.groupedByArea([]), [])
    }

    func testTheDayIsTheCalendarDayWrittenInTheFile() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Pacific/Honolulu"))
        let release = ReleaseNotes.Release(version: "1.0.0", date: "2026-12-06", sections: [])
        let day = try XCTUnwrap(release.day(in: calendar))
        XCTAssertEqual(calendar.dateComponents([.year, .month, .day], from: day), DateComponents(year: 2026, month: 12, day: 6))
        XCTAssertNil(ReleaseNotes.Release(version: "1.0.0", date: "6 December", sections: []).day(in: calendar))
    }

    func testTheRangeRunsFromAfterTheLastSeenVersionToTheCurrentOne() throws {
        let notes = try ReleaseNotes(data: fixture())
        XCTAssertEqual(notes.releases(after: "1.3.1", through: "1.4.0").map(\.version), ["1.4.0", "1.3.2"])
        XCTAssertEqual(notes.releases(after: "1.3.2", through: "1.4.0").map(\.version), ["1.4.0"])
        XCTAssertEqual(notes.releases(after: "1.3.1", through: "1.3.2").map(\.version), ["1.3.2"], "nothing newer than the running build")
        XCTAssertEqual(notes.releases(after: "1.0.0", through: "1.4.0").map(\.version), ["1.4.0", "1.3.2", "1.3.1"])
        XCTAssertEqual(notes.releases(after: nil, through: "1.4.0").map(\.version), ["1.4.0"], "unknown predecessor: only this release")
        XCTAssertEqual(notes.releases(after: "1.4.0", through: "1.4.0"), [])
    }

    func testVersionsCompareByNumberNotByText() {
        XCTAssertEqual(ReleaseVersion.compare("1.3.10", "1.3.9"), .orderedDescending)
        XCTAssertEqual(ReleaseVersion.compare("1.10.0", "1.9.9"), .orderedDescending)
        XCTAssertEqual(ReleaseVersion.compare("1.3.1", "1.3.1"), .orderedSame)
    }

    /// Turkish is the one exception; every other language, including ones added later, reads English.
    func testNotesAreTurkishOnlyForTurkishAndEnglishForEveryoneElse() {
        XCTAssertEqual(ReleaseNotes.Language(appLanguage: "tr"), .turkish)
        XCTAssertEqual(ReleaseNotes.Language(appLanguage: "tr-TR"), .turkish)
        XCTAssertEqual(ReleaseNotes.Language(appLanguage: "en"), .english)
        XCTAssertEqual(ReleaseNotes.Language(appLanguage: "en-GB"), .english)
        XCTAssertEqual(ReleaseNotes.Language(appLanguage: "de"), .english)
        XCTAssertEqual(ReleaseNotes.Language(appLanguage: "az"), .english, "a related language is not Turkish")
        XCTAssertEqual(ReleaseNotes.Language(appLanguage: nil), .english)
        XCTAssertEqual(ReleaseNotes.Language(appLanguage: ""), .english)
    }
}

final class WhatsNewDecisionTests: XCTestCase {
    private func notes() throws -> ReleaseNotes {
        try ReleaseNotes(data: Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/ReleaseNotes/tr.json")))
    }

    private let current = InstalledRelease(build: 140, version: "1.4.0")

    private func decide(stored: InstalledRelease?, current: InstalledRelease? = nil, hadPriorUse: Bool = true,
                        relaunched: Bool = false, onboarding: Bool = false, notes: ReleaseNotes? = nil) throws -> WhatsNewDecision {
        WhatsNewDecision.decide(stored: stored, current: current ?? self.current, hadPriorUse: hadPriorUse,
                                relaunchedByUpdate: relaunched, onboardingPending: onboarding, notes: try notes ?? self.notes())
    }

    func testAFreshInstallShowsNothing() throws {
        XCTAssertEqual(try decide(stored: nil, hadPriorUse: false, relaunched: true), .none)
    }

    func testAnUpdateFromAVersionThatDidNotRecordItselfShowsOnlyTheCurrentRelease() throws {
        XCTAssertEqual(try decide(stored: nil), .card(since: nil))
    }

    func testRestartingIntoTheUpdateOpensTheWindowOtherwiseACard() throws {
        let previous = InstalledRelease(build: 131, version: "1.3.1")
        XCTAssertEqual(try decide(stored: previous, relaunched: true), .window(since: "1.3.1"))
        XCTAssertEqual(try decide(stored: previous), .card(since: "1.3.1"), "installed on quit or started at login")
        XCTAssertEqual(try decide(stored: previous, relaunched: true, onboarding: true), .card(since: "1.3.1"),
                       "never on top of the setup wizard")
    }

    func testTheSameBuildAndADowngradeShowNothing() throws {
        XCTAssertEqual(try decide(stored: current, relaunched: true), .none)
        XCTAssertEqual(try decide(stored: InstalledRelease(build: 150, version: "1.5.0"), relaunched: true), .none)
    }

    func testAFixesOnlyUpdateOpensTheWindowOnlyAfterTheRestartThePersonChose() throws {
        let fixesOnly = InstalledRelease(build: 132, version: "1.3.2")
        let previous = InstalledRelease(build: 131, version: "1.3.1")
        XCTAssertEqual(try decide(stored: previous, current: fixesOnly, relaunched: true), .window(since: "1.3.1"))
        XCTAssertEqual(try decide(stored: previous, current: fixesOnly), .none, "installed on quit or started at login")
        XCTAssertEqual(try decide(stored: previous, current: fixesOnly, relaunched: true, onboarding: true), .none)
        // Skipping the fix release still shows the feature release that came with it.
        XCTAssertEqual(try decide(stored: InstalledRelease(build: 130, version: "1.3.0"), current: fixesOnly), .card(since: "1.3.0"))
    }

    func testWithoutNotesThereIsNothingToShow() {
        XCTAssertEqual(WhatsNewDecision.decide(stored: InstalledRelease(build: 131, version: "1.3.1"), current: current, hadPriorUse: true,
                                               relaunchedByUpdate: true, onboardingPending: false, notes: nil), .none)
    }

    func testTheCardIsShownForItsVersionWithinItsLifetime() {
        let created = Date(timeIntervalSince1970: 1_800_000_000)
        let card = WhatsNewCard(since: "1.3.1", version: "1.4.0", createdAt: created)
        XCTAssertTrue(card.isShown(currentVersion: "1.4.0", now: created.addingTimeInterval(13 * 86_400)))
        XCTAssertFalse(card.isShown(currentVersion: "1.4.0", now: created.addingTimeInterval(14 * 86_400)))
        XCTAssertFalse(card.isShown(currentVersion: "1.4.1", now: created), "a newer update replaces it")
        XCTAssertTrue(card.isShown(currentVersion: "1.4.0", now: created.addingTimeInterval(-3_600)), "a clock set back keeps it")
    }

    func testTheCardSurvivesStorage() throws {
        let card = WhatsNewCard(since: nil, version: "1.4.0", createdAt: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(try JSONDecoder().decode(WhatsNewCard.self, from: JSONEncoder().encode(card)), card)
    }
}
