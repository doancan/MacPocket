import Foundation
import SwiftUI
import XCTest
@testable import MacPocketApp
import MacPocketCore
import MacPocketTestSupport

/// The password prompt for changes started in the Homebrew tab, with a scripted answer in place of the alert.
@MainActor
final class HomebrewPasswordPromptTests: XCTestCase {
    private var questions: [HomebrewPasswordPrompter.Question] = []

    private func prompter(answers: [String?]) -> HomebrewPasswordPrompter {
        var remaining = answers
        return HomebrewPasswordPrompter(helper: "/Applications/MacPocket.app/Contents/MacOS/MacPocket",
                                        portName: "com.doancan.MacPocket.tests.prompt.\(UUID().uuidString)") { [weak self] question in
            self?.questions.append(question)
            return remaining.isEmpty ? nil : remaining.removeFirst()
        }
    }

    func testOnlyARunningRunIsAnswered() async throws {
        let prompter = prompter(answers: ["pw", "pw"])
        let begun = try XCTUnwrap(prompter.begin(title: "wget kur") { "" })
        XCTAssertEqual(begun.environment[HomebrewAskpass.helperVariable], "/Applications/MacPocket.app/Contents/MacOS/MacPocket")
        XCTAssertEqual(begun.environment[HomebrewAskpass.runVariable], begun.run)
        let stranger = await prompter.answer(.init(run: HomebrewAskpass.newRun(), prompt: "Password:"))
        XCTAssertNil(stranger, "a run MacPocket did not start gets nothing")
        XCTAssertTrue(questions.isEmpty, "and nobody is asked")
        let answered = await prompter.answer(.init(run: begun.run, prompt: "Password:"))
        XCTAssertEqual(answered, "pw")
        XCTAssertEqual(questions, [.init(title: "wget kur", again: false)])
        XCTAssertFalse(prompter.end(begun.run))
        let afterEnd = await prompter.answer(.init(run: begun.run, prompt: "Password:"))
        XCTAssertNil(afterEnd, "an ended run is not answered")
        XCTAssertEqual(questions.count, 1)
    }

    func testACancelAnswersTheRestOfTheRun() async throws {
        let prompter = prompter(answers: [nil, "pw"])
        let begun = try XCTUnwrap(prompter.begin(title: "x") { "" })
        let first = await prompter.answer(.init(run: begun.run, prompt: "Password:"))
        let second = await prompter.answer(.init(run: begun.run, prompt: "Password:"))
        XCTAssertNil(first)
        XCTAssertNil(second, "sudo asking again after Cancel does not reopen the prompt")
        XCTAssertEqual(questions.count, 1)
        XCTAssertTrue(prompter.end(begun.run), "the run knows it was cancelled")
    }

    func testARejectedPasswordIsSaidSo() async throws {
        let prompter = prompter(answers: ["wrong", "right"])
        var output = "==> Installing\n"
        let begun = try XCTUnwrap(prompter.begin(title: "x") { output })
        _ = await prompter.answer(.init(run: begun.run, prompt: "Password:"))
        output += "Sorry, try again.\n"
        _ = await prompter.answer(.init(run: begun.run, prompt: "Password:"))
        XCTAssertEqual(questions.map(\.again), [false, true])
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

    // MARK: The tab

    private func model(answers: [String?]) -> (HomebrewModel, ScriptedBrew) {
        let brew = ScriptedBrew()
        let client = HomebrewClient(executable: "/opt/homebrew/bin/brew", runner: brew, gate: HomebrewOperationGate(), modificationDate: { _ in nil })
        let model = HomebrewModel(makeClient: { client }, measure: { _ in nil }, defaults: temporaryDefaults(), busy: { _ in },
                                  passwords: prompter(answers: answers))
        brew.sudo = { [weak model] environment in
            guard let run = environment[HomebrewAskpass.runVariable] else { return nil }
            return await model?.answerForTests(.init(run: run, prompt: "Password:"))
        }
        return (model, brew)
    }

    private func waitUntilIdle(_ model: HomebrewModel) async throws {
        let deadline = Date().addingTimeInterval(5)
        while model.isRunning || model.refreshing {
            guard Date() < deadline else { return XCTFail("still running") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func testAStepThatNeedsAPasswordAsksInMacPocket() async throws {
        let (model, brew) = model(answers: ["pw"])
        await model.load()
        model.perform(.install(.init(kind: .cask, name: "example-desktop")))
        try await waitUntilIdle(model)
        XCTAssertEqual(model.run?.state, .succeeded)
        XCTAssertEqual(questions.count, 1)
        XCTAssertNotNil(brew.environments.last?[HomebrewAskpass.helperVariable])
    }

    func testCancellingThePromptEndsTheStepAsCancelled() async throws {
        let (model, _) = model(answers: [nil])
        await model.load()
        model.perform(.install(.init(kind: .cask, name: "example-desktop")))
        try await waitUntilIdle(model)
        XCTAssertEqual(model.run?.state, .cancelled)
        XCTAssertNil(model.notice, "a cancel is not reported as a failure")
    }
}

/// The new version's capsule keeps its text readable with any accent colour.
final class HomebrewVersionBadgeTests: XCTestCase {
    private func contrast(_ fill: Color.Resolved, light: Bool) -> Double {
        let luminance = HomebrewBadgeText.relativeLuminance(fill)
        return light ? 1.05 / (luminance + 0.05) : (luminance + 0.05) / 0.05
    }

    func testTheTextOnTheCapsuleIsTheMoreReadableOfWhiteAndBlack() {
        let accents: [(Double, Double, Double)] = [(0, 0.478, 1), (1, 0.8, 0), (0.204, 0.78, 0.349), (1, 0.584, 0), (0.557, 0.557, 0.576),
                                                   (0.039, 0.361, 1), (0.761, 0.212, 0.282)]
        for (red, green, blue) in accents {
            let fill = Color(red: red, green: green, blue: blue).mix(with: .black, by: 0.2).resolve(in: EnvironmentValues())
            let light = HomebrewBadgeText.lightText(on: fill)
            XCTAssertGreaterThanOrEqual(contrast(fill, light: light), 4.5, "\(red), \(green), \(blue)")
        }
    }
}
