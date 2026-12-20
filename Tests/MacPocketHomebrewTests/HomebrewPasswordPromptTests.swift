import Foundation
import XCTest
import MacPocketCore
@testable import MacPocketHomebrew
import MacPocketHomebrewTestSupport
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
