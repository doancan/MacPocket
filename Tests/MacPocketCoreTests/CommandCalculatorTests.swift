import XCTest
@testable import MacPocketCore

final class CommandCalculatorTests: XCTestCase {
    private let english = Locale(identifier: "en_US")
    private let turkish = Locale(identifier: "tr_TR")

    private func copied(_ input: String, _ locale: Locale) -> String? {
        CommandCalculator.evaluate(input, locale: locale)?.copyValue
    }

    func testPrecedenceAssociativityAndUnaryMinus() {
        let cases: [(String, String)] = [
            ("1+2*3", "7"), ("(1+2)*3", "9"), ("10 - 4 - 3", "3"), ("100 / 10 / 5", "2"), ("2*3^2", "18"),
            ("2^3^2", "512"), ("(2^3)^2", "64"), ("-2^2", "-4"), ("(-2)^2", "4"), ("2^-1", "0.5"), ("2*-3", "-6"),
            ("--3+1", "4"), ("+3*2", "6"), ("1920*1080", "2073600"), ("7 × 6", "42"), ("9 ÷ 4", "2.25"), ("10 − 4", "6"),
            ("0.1+0.2", "0.3"), ("1/3", "0.333333333333333"), ("4^0.5", "2"), ("2^100", "1.26765060022823E30"),
            ("0xff+1", "256"), ("0xFF", "255"), ("0b1010", "10"), ("0b1010*0x10", "160")
        ]
        for (input, expected) in cases { XCTAssertEqual(copied(input, english), expected, input) }
    }

    func testPercentForms() {
        let cases: [(String, String)] = [
            ("17% of 2450", "416.5"), ("2450 * 17%", "416.5"), ("200 + 10%", "220"), ("200 - 10%", "180"),
            ("%17 of 2450", "416.5"), ("200 + %10", "220"), ("50% * 50%", "0.25"), ("(100 + 50)%*2", "3")
        ]
        for (input, expected) in cases { XCTAssertEqual(copied(input, english), expected, input) }
    }

    func testSpacedOrCombinedDigitsStillCalculate() {
        let cases: [(String, String)] = [("12 - 5", "7"), ("10 / 4", "2.5"), ("(12-5)", "7"), ("12-5*2", "2"), ("-12-5", "-17"),
                                         ("0x10-1", "15"), ("100/7", "14.2857142857143"), ("24/7", "3.42857142857143"),
                                         ("9/11", "0.818181818181818")]
        for (input, expected) in cases { XCTAssertEqual(copied(input, english), expected, input) }
    }

    func testPercentsAddAsPercents() {
        XCTAssertEqual(CommandCalculator.evaluate("10% + 5%", locale: english)?.display, "10% + 5% = 15%")
        XCTAssertEqual(CommandCalculator.evaluate("10% - 5%", locale: turkish)?.result, "%5")
        XCTAssertEqual(CommandCalculator.evaluate("10% + 5%", locale: turkish)?.copyValue, "%15")
        XCTAssertEqual(copied("(10% + 5%) of 200", english), "30")
    }

    func testTheRowEchoesTheInputAsReadInTheLocale() {
        XCTAssertEqual(CommandCalculator.evaluate("1.234*2", locale: turkish)?.display, "1.234 × 2 = 2.468")
        XCTAssertEqual(CommandCalculator.evaluate("1.234*2", locale: english)?.display, "1.234 × 2 = 2.468")
        XCTAssertEqual(CommandCalculator.evaluate("1920*1080", locale: turkish)?.display, "1.920 × 1.080 = 2.073.600")
        XCTAssertEqual(CommandCalculator.evaluate("1920*1080", locale: english)?.display, "1,920 × 1,080 = 2,073,600")
        XCTAssertEqual(CommandCalculator.evaluate("-(3-5)/2", locale: english)?.display, "−(3 − 5) ÷ 2 = 1")
        XCTAssertEqual(CommandCalculator.evaluate("%17 of 2450", locale: turkish)?.display, "%17 of 2.450 = 416,5")
        XCTAssertEqual(CommandCalculator.evaluate("0xff + 1", locale: english)?.display, "0xff + 1 = 256")
    }

    func testNumbersFollowTheLocaleAndAcceptTheDot() {
        let cases: [(String, Locale, String)] = [
            ("12,5*2", turkish, "25"), ("12.5*2", turkish, "25"), ("1.234*2", turkish, "2468"), ("1.234*2", english, "2.468"),
            ("1,234*2", english, "2468"), ("1,234*2", turkish, "2,468"), ("1.250,5*2", turkish, "2501"),
            ("1,250.5*2", english, "2501"), ("1.250,5*2", english, "2501"), ("1.234.567+1", turkish, "1234568"),
            ("1234.567*1", turkish, "1234,567"), ("0.125*8", turkish, "1"), ("0,125*8", english, "1"), ("0.500+1", turkish, "1,5"), ("12,5*2", english, "25"), (",5+1", turkish, "1,5"), ("1/4", turkish, "0,25")
        ]
        for (input, locale, expected) in cases { XCTAssertEqual(copied(input, locale), expected, "\(input) \(locale.identifier)") }
        XCTAssertEqual(CommandCalculator.evaluate("1000000/3", locale: turkish)?.result, "333.333,333333333")
    }

    func testPlainNumbersWordsAndInvalidInputShowNoRow() {
        let inputs = ["", "   ", "42", "-5", "(42)", "50%", "12,5", "ssh 2", "2024", "brightness 50", "ssh", "1+", "*2", "(1+2",
                      "1+2)", "1,2,3+1", "1..2+1", "5.+1", "2 3", "1 + a", "1++", "%%5+1", "0x", "0b2+1", "1e5+1",
                      "2 ** 3", "rm -rf /", "1+2; ls", "5 km", "5 km in kg", "5 kg to c", "5 km in hex", "5 parsec in m",
                      "km in mi", "5 km kaç", "5 km in", "5 m in", "5 ft in", "5 mi in", "5 km to",
                      "2024-12-22", "555-1234", "1-800-555-1234", "22/12/2024", "100/10/5", "1/2/3", "1/2-3", "12-5", "1.5-2", "3 of 5", "50 of 200",
                      "10% + 5", "10% - 5", "50% km in m", "5 km of mi", "5 km mi m", String(repeating: "1+", count: 513) + "1"]
        for input in inputs {
            XCTAssertNil(CommandCalculator.evaluate(input, locale: english), input)
            XCTAssertNil(CommandCalculator.evaluate(input, locale: turkish), input)
        }
    }

    func testUndefinedAndOversizedResultsShowNoRow() {
        for input in ["1/0", "0^-1", "5/(2-2)", "9^9^9", "10^10000", "2^9999", "(-8)^0.5", "10^200*10^200",
                      "0xFFFFFFFFFFFFFFFFF+1", "123456789012345678901234567890123456789+1", "10^-200/10^200"] {
            XCTAssertNil(CommandCalculator.evaluate(input, locale: english), input)
        }
        XCTAssertEqual(copied("0xFFFFFFFFFFFFFFFF+1", english), "18446744073709551616")
        XCTAssertEqual(copied("0^0", english), "1")
    }

    func testDepthAndLengthLimits() {
        let limit = CommandCalculator.maximumDepth
        let nested = String(repeating: "(", count: limit - 2) + "1+1" + String(repeating: ")", count: limit - 2)
        XCTAssertEqual(copied(nested, english), "2")
        let tooDeep = String(repeating: "(", count: limit + 1) + "1+1" + String(repeating: ")", count: limit + 1)
        XCTAssertNil(CommandCalculator.evaluate(tooDeep, locale: english))
        XCTAssertNil(CommandCalculator.evaluate("1+" + String(repeating: "-", count: 10_000) + "1", locale: english))
        XCTAssertNil(CommandCalculator.evaluate(String(repeating: "2^", count: 400) + "2", locale: english))
        let atLimit = "1+1" + String(repeating: " ", count: CommandCalculator.maximumInputBytes - 3)
        XCTAssertEqual(copied(atLimit, english), "2")
        XCTAssertNil(CommandCalculator.evaluate(atLimit + " ", locale: english))
    }

    func testConversionsInEveryFamily() {
        let cases: [(String, String)] = [
            ("12.5 km in mi", "7.76713990297 mi"), ("5 cm to in", "1.96850393701 in"), ("12,5 km mi", "7.76713990297 mi"), ("1 mi to km", "1.609344 km"),
            ("5 in to cm", "12.7 cm"), ("254 cm in in", "100 in"), ("3 ft → m", "0.9144 m"), ("1 nmi -> m", "1,852 m"),
            ("1 yd in mm", "914.4 mm"), ("1 kg in lb", "2.20462262185 lb"), ("16 oz to g", "453.59237 g"),
            ("2 t in kg", "2,000 kg"), ("1 st to kg", "6.35029318 kg"), ("500 mg in g", "0.5 g"),
            ("-40 c in f", "-40 °F"), ("100 °C to °F", "212 °F"), ("32 F in C", "0 °C"), ("0 K in c", "-273.15 °C"),
            ("3.2 GB in MiB", "3,051.7578125 MiB"), ("1 GiB in MB", "1,073.741824 MB"), ("1 TB in TiB", "0.909494701773 TiB"),
            ("1 KB in B", "1,000 B"), ("1 KiB in B", "1,024 B"), ("1 B in bit", "8 bit"), ("100 Mb in MB", "12.5 MB"),
            ("100 mb in Mb", "800 Mbit"), ("1 Gbit to MB", "125 MB"), ("1 TB in bit", "8,000,000,000,000 bit"),
            ("1 B in TB", "1E-12 TB"), ("90 min in h", "1.5 h"), ("1 day in hours", "24 h"), ("2 weeks in d", "14 d"),
            ("1500 ms in s", "1.5 s"), ("1 h in s", "3,600 s"), ("2*3 km in m", "6,000 m"), ("1 km in km", "1 km")
        ]
        for (input, expected) in cases { XCTAssertEqual(CommandCalculator.evaluate(input, locale: english)?.result, expected, input) }
    }

    func testTurkishConversion() {
        let answer = CommandCalculator.evaluate("12,5 km kaç mil", locale: turkish)
        XCTAssertEqual(answer?.display, "12,5 km = 7,76713990297 mi")
        XCTAssertEqual(answer?.copyValue, "7,76713990297")
        XCTAssertEqual(CommandCalculator.evaluate("90 dk kac saat", locale: turkish)?.result, "1,5 h")
        XCTAssertEqual(CommandCalculator.evaluate("2 gün saniye", locale: turkish)?.result, "172.800 s")
        XCTAssertEqual(CommandCalculator.evaluate("1 TB in bit", locale: turkish)?.copyValue, "8000000000000")
        XCTAssertEqual(CommandCalculator.evaluate("0.250 GB in MB", locale: turkish)?.result, "250 MB")
        XCTAssertNil(CommandCalculator.evaluate("0.125.000+1", locale: turkish))
    }

    func testEveryUnitHasAnAliasThatReadsBackToIt() {
        for unit in CalculatorUnit.allCases {
            XCTAssertEqual(CalculatorUnit(alias: unit.symbol), unit, unit.symbol)
            XCTAssertNotNil(CommandCalculator.evaluate("1 \(unit.symbol) in \(unit.symbol)", locale: english), unit.symbol)
        }
    }

    /// Random strings over the parser's alphabet never trap and never take long; a fixed seed keeps runs identical.
    func testRandomInputNeverTraps() {
        let pieces = ["0", "1", "7", "9", "42", "0x", "0b", "ff", "1", ".", ",", "+", "-", "−", "*", "×", "/", "÷", "^",
                      "%", "(", ")", " ", "of", "in", "to", "kaç", "→", "->", "km", "mi", "GB", "GiB", "Mb", "°C", "f",
                      "min", "h", "1e", "99999999999999999999", "ş", "€", "\n"]
        var generator = SplitMix64(seed: 0x5EED)
        var answered = 0
        for _ in 0..<20_000 {
            let length = Int.random(in: 1...24, using: &generator)
            let input = (0..<length).map { _ in pieces.randomElement(using: &generator)! }.joined()
            for locale in [english, turkish] where CommandCalculator.evaluate(input, locale: locale) != nil { answered += 1 }
        }
        XCTAssertGreaterThan(answered, 0, "the alphabet produces some valid calculations, so the loop reaches evaluation")
    }
}

/// A seedable generator (the system one is not): https://prng.di.unimi.it/splitmix64.c
private struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
