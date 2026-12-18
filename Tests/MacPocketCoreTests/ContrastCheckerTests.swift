import Testing
@testable import MacPocketCore

struct ContrastCheckerTests {
    @Test func blackOnWhiteIsTheHighestRatio() throws {
        let ratio = ContrastChecker.ratio(try #require(SRGBColor(hex: "#000")), try #require(SRGBColor(hex: "#FFFFFF")))
        #expect(abs(ratio - 21) < 0.0001)
        #expect(ContrastChecker.ratio(try #require(SRGBColor(hex: "fff")), try #require(SRGBColor(hex: "000"))) == ratio, "order does not matter")
    }

    @Test func thresholdsAreNotRounded() throws {
        let white = try #require(SRGBColor(hex: "#FFFFFF"))
        let passing = ContrastChecker.Result(foreground: try #require(SRGBColor(hex: "#767676")), background: white)
        #expect(abs(passing.ratio - 4.54) < 0.01)
        #expect(passing.passes(.normalAA) && passing.passes(.largeAAA) && !passing.passes(.normalAAA))
        let failing = ContrastChecker.Result(foreground: try #require(SRGBColor(hex: "#777777")), background: white)
        #expect(failing.ratio < 4.5 && failing.ratio > 4.47)
        #expect(!failing.passes(.normalAA), "4.48:1 does not round up to 4.5:1")
        #expect(failing.passes(.largeAA) && failing.passes(.nonText))
        #expect(ContrastChecker.displayedRatio(4.4999) == 4.49, "shown cut so a failing ratio never reads 4.50")
    }

    @Test(arguments: [("#abc", "#AABBCC"), ("ABCDEF", "#ABCDEF"), ("  #a1B2c3 ", "#A1B2C3")])
    func hexIsReadInItsUsualForms(input: String, expected: String) {
        #expect(SRGBColor(hex: input)?.hex == expected)
    }

    @Test(arguments: ["", "#12", "#12345", "zzzzzz", "#1234567", "#ABCDEFAA"])
    func otherTextIsNotAColor(input: String) {
        #expect(SRGBColor(hex: input) == nil)
    }

    @Test func componentsRoundTripThroughHex() {
        #expect(SRGBColor(red: 1, green: 0.5, blue: 0).hex == "#FF8000")
        #expect(SRGBColor(red: 1.2, green: -0.1, blue: 0.2).hex == "#FF0033", "out-of-range components are clamped")
    }
}
