import SwiftUI
import XCTest
@testable import MacPocketHomebrew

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
