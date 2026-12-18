import XCTest
@testable import MacPocketApp

/// A settings change that would move Desktop files at once is kept only when the user says "Şimdi Topla".
@MainActor final class DesktopTidySettingQuestionTests: XCTestCase {
    func testClosingTheQuestionWithoutAnAnswerPutsTheSettingBack() {
        var enabled = true
        var question = DesktopTidySettingQuestion()
        question.ask { enabled = false }
        question.dismiss()
        XCTAssertFalse(enabled, "the panel closing is the same as Vazgeç")
        XCTAssertFalse(question.isAsking)
    }

    func testConfirmingKeepsTheSettingEvenWhenTheDialogClosesAfterwards() {
        var enabled = true
        var question = DesktopTidySettingQuestion()
        question.ask { enabled = false }
        question.confirm()
        question.dismiss()
        XCTAssertTrue(enabled)
    }

    func testDismissingTwiceRevertsOnce() {
        var reverts = 0
        var question = DesktopTidySettingQuestion()
        question.ask { reverts += 1 }
        question.dismiss()
        question.dismiss()
        XCTAssertEqual(reverts, 1)
    }
}
