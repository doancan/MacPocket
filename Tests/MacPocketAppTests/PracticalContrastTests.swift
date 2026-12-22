import MacPocketCore
import SwiftUI
import XCTest
@testable import MacPocketApp

@MainActor
final class PracticalContrastTests: XCTestCase {
    func testTheWorkspaceRunGivesTheRatioAndEachCriterion() throws {
        let result = try PracticalContrastPanel.summary(foreground: "#767676", background: "#FFFFFF")
        XCTAssertEqual(result.notes.count, ContrastChecker.Criterion.allCases.count)
        XCTAssertTrue(result.text.hasSuffix(":1"))
        XCTAssertThrowsError(try PracticalContrastPanel.summary(foreground: "#12", background: "#FFFFFF"))
    }

    func testTheContrastToolRenders() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        for (name, foreground, background) in [("pass", "#1D1D1F", "#FFFFFF"), ("mixed", "#777777", "#FFFFFF"), ("invalid", "#12", "#FFFFFF")] {
            let workspace = PracticalWorkspace(defaults: nil)
            workspace.selected = .contrast
            var draft = PracticalDraft()
            draft.foreground = foreground
            draft.background = background
            workspace.update(draft, for: .contrast)
            try PageRenderHarness.render(PracticalToolsView(workspace: workspace), name: "practical-contrast-\(name)", into: directory,
                                         variants: [.init(name: "light", width: 1_000, height: 900, dark: false),
                                                    .init(name: "dark", width: 1_000, height: 900, dark: true)])
        }
    }
}
