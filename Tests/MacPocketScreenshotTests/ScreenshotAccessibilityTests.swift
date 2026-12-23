import XCTest
@testable import MacPocketCore
@testable import MacPocketScreenshot

/// The names VoiceOver reads and the tooltips show for the editor's colors and weights.
@MainActor
final class ScreenshotAccessibilityTests: XCTestCase {
    func testEveryPaletteColorAndWeightHasItsOwnName() {
        let colors = AnnotationColor.palette.map(\.title)
        XCTAssertFalse(colors.contains("Renk"), "a palette color without a name of its own")
        for (index, title) in colors.enumerated() { XCTAssertFalse(colors[..<index].contains(title)) }
        let weights = ScreenshotEditorView.weightTitles
        XCTAssertEqual(weights.count, 3)
        for (index, title) in weights.enumerated() { XCTAssertFalse(weights[..<index].contains(title)) }
    }

    func testAPreviewCardAppearsInPlaceWithReduceMotion() {
        let frame = NSRect(x: 16, y: 16, width: 236, height: 168)
        XCTAssertEqual(QuickAccessCard.entranceFrame(for: frame, reduceMotion: true), frame)
        XCTAssertEqual(QuickAccessCard.entranceFrame(for: frame, reduceMotion: false).maxX, frame.maxX - 40, "slides in from the left edge")
    }
}
