import MacPocketCore
import XCTest
@testable import MacPocketApp

/// The weekly clean's result stays on the Automation tab, so it is seen even with notifications off.
@MainActor
final class SystemDataAutoCleanResultTests: XCTestCase {
    func testAFailureIsKeptAndNeedsAttention() {
        let result = SystemDataAutomationService.weeklyResult(message: ["2 öğe silindi; 1 GB boşaldı."], failures: "“Geçici dosyalar”: izin yok.",
                                                              openAppRows: [], removedAny: true)
        XCTAssertTrue(result.text.contains("izin yok"), result.text)
        XCTAssertTrue(result.needsAttention)
    }

    /// Xcode open at every run: nothing went, and the page says why instead of only a date.
    func testNothingCleanedBecauseAppsWereOpenIsSaid() {
        let result = SystemDataAutomationService.weeklyResult(message: [], failures: nil, openAppRows: ["Xcode DerivedData", "Xcode arşivleri"],
                                                              removedAny: false)
        XCTAssertTrue(result.text.hasPrefix(String(localized: "Hiçbir öğe temizlenmedi.")), result.text)
        XCTAssertTrue(result.text.contains("Xcode DerivedData"), result.text)
        XCTAssertTrue(result.needsAttention)
    }

    func testNothingToCleanIsCalm() {
        let result = SystemDataAutomationService.weeklyResult(message: [], failures: nil, openAppRows: [], removedAny: false)
        XCTAssertEqual(result.text, String(localized: "Kaldırılacak güvenli öğe yoktu."))
        XCTAssertFalse(result.needsAttention)
    }

    func testTheResultIsSavedWithTheState() {
        let defaults = temporaryDefaults()
        var state = SystemDataAutomationState()
        state.lastAutoCleanResult = SystemDataAutoCleanResult(text: "x", needsAttention: true)
        state.save(to: defaults)
        XCTAssertEqual(SystemDataAutomationState.load(from: defaults).lastAutoCleanResult, state.lastAutoCleanResult)
    }
}
