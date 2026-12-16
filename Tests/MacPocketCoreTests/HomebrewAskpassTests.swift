import Foundation
import Testing
@testable import MacPocketCore

struct HomebrewAskpassTests {
    @Test func aRunIsSixtyFourHexDigitsAndNeverRepeats() {
        let runs = (0..<50).map { _ in HomebrewAskpass.newRun() }
        #expect(Set(runs).count == runs.count)
        #expect(runs.allSatisfy { HomebrewAskpass.Request(run: $0, prompt: "Password:").isWellFormed })
    }

    @Test func theEnvironmentNamesTheHelperAndARunBrewPassesOn() {
        let environment = HomebrewAskpass.environment(helper: "/Applications/MacPocket.app/Contents/MacOS/MacPocket", run: "r")
        #expect(environment == ["SUDO_ASKPASS": "/Applications/MacPocket.app/Contents/MacOS/MacPocket", "HOMEBREW_MACPOCKET_PROMPT_RUN": "r"])
        // bin/brew keeps only HOMEBREW_ variables; brew hides ones that look like secrets during evaluation.
        #expect(HomebrewAskpass.runVariable.hasPrefix("HOMEBREW_"))
        #expect(HomebrewAskpass.runVariable.range(of: "cookie|key|token|password|passphrase|auth", options: [.regularExpression, .caseInsensitive]) == nil)
    }

    @Test func onlyALaunchWithTheRunVariableIsAHelperRequest() {
        #expect(HomebrewAskpass.request(arguments: ["MacPocket"], environment: ["HOME": "/Users/x"]) == nil)
        #expect(HomebrewAskpass.request(arguments: ["MacPocket", "Password:"], environment: [:]) == nil)
        #expect(HomebrewAskpass.request(arguments: ["MacPocket", "Password:"], environment: ["HOMEBREW_MACPOCKET_PROMPT_RUN": "abc"])
                == .init(run: "abc", prompt: "Password:"))
        // Started with the variable but no prompt: still a request, never an app launch.
        #expect(HomebrewAskpass.request(arguments: ["MacPocket"], environment: ["HOMEBREW_MACPOCKET_PROMPT_RUN": "abc"]) != nil)
    }

    @Test func aRunMacPocketDidNotMakeIsNotSent() {
        for run in ["", "abc", String(repeating: "g", count: 64), String(repeating: "a", count: 65)] {
            #expect(!HomebrewAskpass.Request(run: run, prompt: "Password:").isWellFormed)
            #expect(throws: HomebrewAskpass.TransportError.invalid) {
                try HomebrewAskpass.send(.init(run: run, prompt: "Password:"), portName: "unused", timeout: 1)
            }
        }
    }

    @Test func theAnswerComesBackThroughThePort() async throws {
        let port = "com.doancan.MacPocket.tests.askpass.\(UUID().uuidString)"
        let known = HomebrewAskpass.newRun()
        let listener = try HomebrewAskpassListener(portName: port) { request in
            request.run == known ? "s3cret pass" : nil
        }
        defer { listener.stop() }
        let answered = try await Task.detached { try HomebrewAskpass.send(.init(run: known, prompt: "Password:"), portName: port, timeout: 5) }.value
        #expect(answered == "s3cret pass")
        let unknown = try await Task.detached { try HomebrewAskpass.send(.init(run: HomebrewAskpass.newRun(), prompt: "Password:"), portName: port, timeout: 5) }.value
        #expect(unknown == nil)
    }

    @Test func withoutTheAppTheHelperGetsNoAnswer() {
        #expect(throws: HomebrewAskpass.TransportError.notRunning) {
            try HomebrewAskpass.send(.init(run: HomebrewAskpass.newRun(), prompt: "Password:"), portName: "com.doancan.MacPocket.tests.none.\(UUID().uuidString)", timeout: 1)
        }
    }

    @Test func sudoMessagesBecomeClearErrors() {
        let command = "/opt/homebrew/bin/brew install --cask x"
        #expect(HomebrewOutputClassifier.error(status: 1, output: "sudo: 3 incorrect password attempts", command: command) == .passwordRejected)
        #expect(HomebrewOutputClassifier.error(status: 1, output: "sudo is unavailable or disabled by HOMEBREW_NO_SUDO.", command: command) == .notAdministrator)
        #expect(HomebrewOutputClassifier.error(status: 1, output: "sudo: no password was provided\nsudo: a password is required", command: command)
                == .needsPassword(command: command))
    }
}
