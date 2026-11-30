import XCTest
import MacPocketCore
@testable import MacPocketApp

/// A tile that fails must say so, and a page that stopped updating must not look alive. The Overview read only
/// `model.error`: a failed app inventory left "…" on the Applications tile forever, a failed speed test kept the old
/// result, and paused monitoring froze every reading without any sign of it.
final class OverviewStatesTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    // MARK: Banner

    func testAFreshLiveReadingHasNoBanner() {
        XCTAssertEqual(OverviewBanner.make(paused: false, error: nil, lastUpdate: now - 2, refreshSeconds: 2, now: now), .none)
    }

    func testNoReadingYetIsNotAnAlarm() {
        XCTAssertEqual(OverviewBanner.make(paused: false, error: nil, lastUpdate: nil, refreshSeconds: 2, now: now), .none)
    }

    func testPausedMonitoringIsSaidOutLoud() {
        XCTAssertEqual(OverviewBanner.make(paused: true, error: nil, lastUpdate: now - 600, refreshSeconds: 2, now: now), .paused)
    }

    func testAnErrorWinsOverPaused() {
        XCTAssertEqual(OverviewBanner.make(paused: true, error: "boom", lastUpdate: now, refreshSeconds: 2, now: now), .error("boom"))
    }

    func testReadingsThatStoppedArrivingAreStale() {
        XCTAssertEqual(OverviewBanner.make(paused: false, error: nil, lastUpdate: now - 11, refreshSeconds: 2, now: now), .stale,
                       "more than ten seconds without a reading at a two second interval")
        XCTAssertEqual(OverviewBanner.make(paused: false, error: nil, lastUpdate: now - 29, refreshSeconds: 10, now: now), .none,
                       "three intervals of ten seconds are still fine")
        XCTAssertEqual(OverviewBanner.make(paused: false, error: nil, lastUpdate: now - 31, refreshSeconds: 10, now: now), .stale)
    }

    // MARK: Applications tile

    func testAFailedInventoryIsNotAnEndlessEllipsis() {
        let text = ApplicationsTileText.make(loaded: false, failed: true, count: 0, updatesChecked: false, updateCount: 0)
        XCTAssertEqual(text.value, "—")
        XCTAssertEqual(text.caption, String(localized: "Uygulamalar okunamadı"))
        XCTAssertTrue(text.isProblem)
    }

    func testLoadingShowsAnEllipsisAndSaysSo() {
        let text = ApplicationsTileText.make(loaded: false, failed: false, count: 0, updatesChecked: false, updateCount: 0)
        XCTAssertEqual(text.value, "…")
        XCTAssertEqual(text.caption, String(localized: "Okunuyor…"))
        XCTAssertFalse(text.isProblem)
    }

    func testNoUpdatesFoundIsSaidPlainly() {
        let text = ApplicationsTileText.make(loaded: true, failed: false, count: 142, updatesChecked: true, updateCount: 0)
        XCTAssertEqual(text.value, "142")
        XCTAssertEqual(text.caption, String(localized: "Hepsi güncel"))
    }

    func testUpdatesAreCountedAndUncheckedIsSaid() {
        XCTAssertEqual(ApplicationsTileText.make(loaded: true, failed: false, count: 142, updatesChecked: false, updateCount: 0).caption,
                       String(localized: "Güncellemeler denetlenmedi"))
        XCTAssertEqual(ApplicationsTileText.make(loaded: true, failed: false, count: 142, updatesChecked: true, updateCount: 3).caption,
                       String(localized: "3 güncelleme hazır"))
    }

    func testAStaleInventoryAfterAFailedReloadStillShowsItsCount() {
        let text = ApplicationsTileText.make(loaded: true, failed: true, count: 142, updatesChecked: true, updateCount: 0)
        XCTAssertEqual(text.value, "142", "the earlier inventory is still useful")
        XCTAssertTrue(text.isProblem)
    }

    // MARK: Keep Awake

    func testAFailedKeepAwakeSaysSoInsteadOfTheUsualSentence() {
        XCTAssertEqual(AwakeCaption.make(holders: [], error: "denied"), String(localized: "Uyanık tutulamadı"))
    }
}
