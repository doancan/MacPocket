import MacPocketCore
import SwiftUI
import XCTest
@testable import MacPocketApp

@MainActor
final class PracticalRegexTests: XCTestCase {
    func testTheResultFollowsThePatternAsItIsTyped() async throws {
        let workspace = PracticalWorkspace(defaults: nil)
        workspace.selected = .regex
        var draft = PracticalDraft()
        draft.input = "ali@ornek.com"
        draft.pattern = #"(\w+)@"#
        workspace.update(draft, for: .regex)
        for _ in 0..<100 where workspace.results[.regex] == nil { try await Task.sleep(for: .milliseconds(20)) }
        let result = try XCTUnwrap(workspace.results[.regex], "no Run press is needed")
        XCTAssertTrue(result.text.contains(#""ali@""#))
        XCTAssertTrue(result.text.contains(#"1: "ali""#))
    }

    func testABadPatternShowsWhyWithoutLoopingOnTheError() async throws {
        let workspace = PracticalWorkspace(defaults: nil)
        workspace.selected = .regex
        var draft = PracticalDraft()
        draft.input = "a"
        draft.pattern = "(a"
        workspace.update(draft, for: .regex)
        for _ in 0..<100 where workspace.errors[.regex] == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(workspace.errors[.regex], RegexTesterError.invalidPattern.localizedDescription)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertNil(workspace.running)
    }

    func testTheRegexToolRenders() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let workspace = PracticalWorkspace(defaults: nil)
        workspace.selected = .regex
        let draft = PracticalExecution.example(.regex, draft: PracticalDraft())
        workspace.update(draft, for: .regex)
        let expectation = expectation(description: "result")
        Task { @MainActor in
            while workspace.results[.regex] == nil { try? await Task.sleep(for: .milliseconds(20)) }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 5)
        try PageRenderHarness.render(PracticalToolsView(workspace: workspace), name: "practical-regex", into: directory,
                                     variants: [.init(name: "light", width: 1_000, height: 1_000, dark: false),
                                                .init(name: "dark", width: 1_000, height: 1_000, dark: true)])
    }
}
