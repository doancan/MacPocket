import Foundation
import XCTest
@testable import MacPocketApp
import MacPocketCore
@testable import MacPocketHomebrew

/// The app's own brew uninstall (Applications) asks through the Homebrew password prompt.
@MainActor
final class HomebrewUninstallPromptTests: XCTestCase {
    private var questions: [HomebrewPasswordPrompter.Question] = []

    private func prompter(answers: [String?]) -> HomebrewPasswordPrompter {
        var remaining = answers
        return HomebrewPasswordPrompter(helper: "/Applications/MacPocket.app/Contents/MacOS/MacPocket",
                                        portName: "com.doancan.MacPocket.tests.prompt.\(UUID().uuidString)") { [weak self] question in
            self?.questions.append(question)
            return remaining.isEmpty ? nil : remaining.removeFirst()
        }
    }

    /// Removing a cask's app from Applications feeds brew's output to the same prompt.
    func testAnAppRemovalTellsARejectedPasswordFromItsOutput() async throws {
        let prompter = prompter(answers: ["wrong", "right"])
        let log = HomebrewUninstallLog()
        let begun = try XCTUnwrap(prompter.begin(title: "brew uninstall --cask x") { log.text })
        log.append("==> Uninstalling Cask x\n")
        _ = await prompter.answer(.init(run: begun.run, prompt: "Password:"))
        log.append("Sorry, try again.\n")
        _ = await prompter.answer(.init(run: begun.run, prompt: "Password:"))
        XCTAssertEqual(questions.map(\.again), [false, true])
    }
}
