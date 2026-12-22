import Foundation

/// What the Command Bar shows on its first row for a calculation or a unit conversion.
public struct CalculatorAnswer: Equatable, Sendable {
    /// The input as it was read, with numbers in the locale's format, so a misread separator is visible.
    public let expression: String
    /// The result in the locale's format; a conversion carries the target unit's symbol.
    public let result: String
    /// The bare number for the pasteboard, with the locale's decimal separator: no grouping separators and no unit. A
    /// percent keeps its sign (`%15`), since the bare 15 would read as a different value.
    public let copyValue: String

    public var display: String { expression + " = " + result }
}

/// Arithmetic and unit conversion typed into the Command Bar. A small recursive-descent parser on `Decimal`, never
/// `NSExpression`, which raises an Objective-C exception Swift cannot catch on bad input.
///
/// Grammar:
/// - Arithmetic: `+ - − * × / ÷ ^ ( )`, unary minus and plus, `^` binds tighter than unary minus and is
///   right-associative (`-2^2` is −4, `2^3^2` is 512). `%` is a percent, before or after its number (`%17`,
///   `17%`): `y + x%` and `y - x%` add or take that share of `y`, `x% of y` and `y * x%` take it, and `x% ± z%`
///   stays a percent. `of` follows a percent only, and a percent on the left of `±` needs a percent on the right.
///   Integer literals `0x…` and `0b…` are read as hexadecimal and binary.
/// - Conversion: `<arithmetic> <unit> [in | to | kaç | → | ->] <unit>`, such as `12,5 km in mi` or `12,5 km mi`.
///   The units are a fixed alias table (`CalculatorUnit`), never guessed; both must be of one family.
/// - Numbers: the locale's decimal separator, and the dot as well. With both separators present the last one is
///   the decimal one; a lone separator followed by exactly three digits is the locale's grouping separator
///   (`1.234` is 1234 in Turkish, 1.234 in English); any other lone separator is the decimal one.
///
/// Nil means "not a calculation", and no row is shown: a plain number (`42`, `-5`, `(42)`, `50%`) or words
/// (`ssh 2`); a date or phone number written as unspaced numbers joined by `-`, or by `/` three or more times
/// (`2024-12-22`, `555-1234`, `22/12/2024`), while `12 - 5`, `(12-5)` and `1/3` calculate; a conversion without its target unit (`5 km in`);
/// anything that does not parse; and division by zero, overflow and over-large exponents.
public enum CommandCalculator {
    /// The same input bound as `ParameterCommand.parse`.
    public static let maximumInputBytes = 1024
    /// Nested parentheses, unary signs and `^` chains together; deeper input is refused, not recursed into.
    static let maximumDepth = 32
    /// `9^9^9` is refused instead of computed: integer powers beyond this overflow `Decimal` anyway.
    static let maximumIntegerExponent = 9_999
    /// `Decimal` keeps 38 significant digits; a longer literal would be silently rounded.
    static let maximumLiteralDigits = 38
    /// Temperatures are rounded to a billionth of a degree.
    private static let temperatureScale = 1e9

    public static func evaluate(_ input: String, locale: Locale = AppLocale.current) -> CalculatorAnswer? {
        guard input.utf8.count <= maximumInputBytes else { return nil }
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let tokens = Tokenizer.tokens(text, locale: locale) else { return nil }
        let wordCount = tokens.reversed().prefix { $0.isWordLike }.count
        guard wordCount > 0 else { return isDateOrNumberShape(text) ? nil : arithmetic(tokens, locale: locale) }
        return conversion(quantity: Array(tokens.dropLast(wordCount)), words: Array(tokens.suffix(wordCount)), locale: locale)
    }

    /// Numbers joined with no spaces by `-` (`2024-12-22`, `555-1234`), or by `/` three or more times (`22/12/2024`):
    /// how dates and phone numbers are written, not sums. Two numbers and one `/` (`1/3`) stay a division.
    private static func isDateOrNumberShape(_ text: String) -> Bool {
        let parts = text.split(omittingEmptySubsequences: false) { $0 == "-" || $0 == "/" }
        guard text.contains("-") || parts.count > 2 else { return false }
        return parts.count > 1 && parts.allSatisfy { part in
            part.first.map { $0.isASCII && $0.isNumber } == true
                && part.allSatisfy { ($0.isASCII && $0.isNumber) || $0 == "." || $0 == "," }
        }
    }

    private static func arithmetic(_ tokens: [Token], locale: Locale) -> CalculatorAnswer? {
        var parser = Parser(tokens: tokens, locale: locale)
        guard let operand = parser.parse(), parser.isCalculation else { return nil }
        guard operand.isPercent else {
            return CalculatorAnswer(expression: parser.echo, result: NumberDisplay.decimal(operand.value, locale: locale, grouping: true),
                                    copyValue: NumberDisplay.decimal(operand.value, locale: locale, grouping: false))
        }
        guard let percent = Arithmetic.multiply(operand.value, 100) else { return nil }
        return CalculatorAnswer(expression: parser.echo, result: NumberDisplay.percent(percent, locale: locale, grouping: true),
                                copyValue: NumberDisplay.percent(percent, locale: locale, grouping: false))
    }

    private static func conversion(quantity: [Token], words: [Token], locale: Locale) -> CalculatorAnswer? {
        let units: (source: Token, target: Token)
        switch words.count {
        case 2 where !words[1].isConnector: units = (words[0], words[1])
        case 3 where words[1].isConnector: units = (words[0], words[2])
        default: return nil
        }
        guard case .word(let sourceWord) = units.source, case .word(let targetWord) = units.target,
              let source = CalculatorUnit(alias: sourceWord), let target = CalculatorUnit(alias: targetWord),
              source.family == target.family, !quantity.isEmpty else { return nil }
        var parser = Parser(tokens: quantity, locale: locale)
        guard let amount = parser.parse(), !amount.isPercent else { return nil }
        var value = Measurement(value: NSDecimalNumber(decimal: amount.value).doubleValue, unit: source.dimension)
            .converted(to: target.dimension).value
        // The offset of a temperature scale leaves noise in absolute terms (32 °F is 2e-12 °C), not relative ones.
        if source.family == .temperature { value = (value * temperatureScale).rounded() / temperatureScale }
        guard value.isFinite, abs(value) < 1e100 else { return nil }
        return CalculatorAnswer(expression: parser.echo + " " + source.symbol,
                                result: NumberDisplay.double(value, locale: locale, grouping: true) + " " + target.symbol,
                                copyValue: NumberDisplay.double(value, locale: locale, grouping: false))
    }
}

// MARK: - Tokens

private enum Token: Equatable {
    case number(Decimal, echo: String, prefixed: Bool)
    case symbol(Character)
    case word(String)
    case arrow

    var isWordLike: Bool {
        switch self {
        case .word(let word): word.lowercased() != "of"
        case .arrow: true
        case .number, .symbol: false
        }
    }

    var isConnector: Bool {
        switch self {
        case .arrow: true
        case .word(let word): ["in", "to", "kaç", "kac"].contains(word.lowercased())
        case .number, .symbol: false
        }
    }
}

private enum Tokenizer {
    private static let operators: [Character: Character] = [
        "+": "+", "-": "-", "−": "-", "*": "*", "×": "*", "/": "/", "÷": "/", "^": "^", "%": "%", "(": "(", ")": ")"
    ]

    static func tokens(_ text: String, locale: Locale) -> [Token]? {
        let characters = Array(text)
        var tokens: [Token] = []
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character.isWhitespace { index += 1; continue }
            if character == "→" { tokens.append(.arrow); index += 1; continue }
            if character == "-", index + 1 < characters.count, characters[index + 1] == ">" {
                tokens.append(.arrow); index += 2; continue
            }
            if let symbol = operators[character] { tokens.append(.symbol(symbol)); index += 1; continue }
            switch prefixedInteger(characters, from: index) ?? number(characters, from: index, locale: locale) {
            case .token(let token, let end): tokens.append(token); index = end; continue
            case .invalid: return nil
            case .none: break
            }
            guard isWordCharacter(character) else { return nil }
            let end = characters[index...].firstIndex { !isWordCharacter($0) } ?? characters.count
            tokens.append(.word(String(characters[index..<end])))
            index = end
        }
        return tokens
    }

    /// A literal that starts like a number but is not one (`1,2,3`, `0xFFFFFFFFFFFFFFFFF`) refuses the whole input.
    private enum Scan { case token(Token, end: Int), invalid }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character == "°"
    }

    private static func isDigit(_ character: Character) -> Bool { character.isASCII && character.isNumber }

    /// `0x…` or `0b…`; nil when the prefix is not followed by a digit of that base, so `0b` alone stays a zero and a
    /// word.
    private static func prefixedInteger(_ characters: [Character], from start: Int) -> Scan? {
        guard characters[start] == "0", start + 2 < characters.count else { return nil }
        let radix: UInt64
        switch characters[start + 1] {
        case "x", "X": radix = 16
        case "b", "B": radix = 2
        default: return nil
        }
        var value: UInt64 = 0
        var index = start + 2
        while index < characters.count, let digit = characters[index].hexDigitValue, UInt64(digit) < radix {
            let (shifted, overflowShift) = value.multipliedReportingOverflow(by: radix)
            let (sum, overflowAdd) = shifted.addingReportingOverflow(UInt64(digit))
            guard !overflowShift, !overflowAdd else { return .invalid }
            value = sum
            index += 1
        }
        guard index > start + 2 else { return nil }
        let echo = String(characters[start..<index])
        return .token(.number(Decimal(value), echo: echo, prefixed: true), end: index)
    }

    private static func number(_ characters: [Character], from start: Int, locale: Locale) -> Scan? {
        let startsNumber = isDigit(characters[start])
            || ([".", ","].contains(characters[start]) && start + 1 < characters.count && isDigit(characters[start + 1]))
        guard startsNumber else { return nil }
        let end = characters[start...].firstIndex { !isDigit($0) && $0 != "." && $0 != "," } ?? characters.count
        guard let value = NumberLiteral.value(String(characters[start..<end]), locale: locale) else { return .invalid }
        return .token(.number(value, echo: NumberDisplay.echo(value, locale: locale), prefixed: false), end: end)
    }
}

enum NumberLiteral {
    /// The value of digits with `.` and `,` separators, read as the documentation of `CommandCalculator` explains.
    static func value(_ literal: String, locale: Locale) -> Decimal? {
        let separators = literal.filter { $0 == "." || $0 == "," }
        let localeDecimal: Character = locale.decimalSeparator == "," ? "," : "."
        let decimalSeparator: Character?
        if Set(separators).count == 2 {
            decimalSeparator = separators.last
        } else if let only = separators.first {
            if separators.count > 1 { decimalSeparator = nil }
            else {
                let parts = literal.split(separator: only, omittingEmptySubsequences: false)
                // `0.125` is never 125: a group cannot start with a zero.
                let looksGrouped = parts.count == 2 && (1...3).contains(parts[0].count) && parts[0].first != "0" && parts[1].count == 3
                decimalSeparator = looksGrouped && only != localeDecimal ? nil : only
            }
        } else {
            decimalSeparator = nil
        }
        var integerPart = Substring(literal)
        var fractionPart = Substring("")
        if let decimalSeparator {
            let parts = literal.split(separator: decimalSeparator, omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[1].isEmpty, parts[1].allSatisfy(\.isASCII), parts[1].allSatisfy(\.isNumber) else { return nil }
            integerPart = parts[0]
            fractionPart = parts[1]
        }
        guard let digits = groupedDigits(integerPart), digits.count + fractionPart.count <= CommandCalculator.maximumLiteralDigits,
              !(digits.isEmpty && fractionPart.isEmpty) else { return nil }
        let posix = (digits.isEmpty ? "0" : digits) + (fractionPart.isEmpty ? "" : "." + fractionPart)
        return Decimal(string: posix, locale: Locale(identifier: "en_US_POSIX"))
    }

    /// The digits of an integer part, with any one grouping separator in valid places (`1.234.567`); nil otherwise.
    private static func groupedDigits(_ part: Substring) -> String? {
        guard let separator = part.first(where: { $0 == "." || $0 == "," }) else { return String(part) }
        let groups = part.split(separator: separator, omittingEmptySubsequences: false)
        guard let first = groups.first, (1...3).contains(first.count), first.first != "0", groups.dropFirst().allSatisfy({ $0.count == 3 }),
              groups.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { return nil }
        return groups.joined()
    }
}

// MARK: - Parser

/// An operand and whether it is a bare percent (`17%`), which `+` and `-` read as a share of their left side.
private struct Operand {
    var value: Decimal
    var isPercent = false
}

private struct Parser {
    let tokens: [Token]
    let locale: Locale
    private var index = 0
    private var depth = 0
    private(set) var echo = ""
    /// A binary operator or a `0x`/`0b` literal: what makes the input a calculation rather than a number.
    private(set) var isCalculation = false

    init(tokens: [Token], locale: Locale) {
        self.tokens = tokens
        self.locale = locale
    }

    mutating func parse() -> Operand? {
        guard let operand = expression(), index == tokens.count else { return nil }
        return operand
    }

    private var current: Token? { index < tokens.count ? tokens[index] : nil }

    private func peekSymbol() -> Character? {
        if case .symbol(let symbol) = current { symbol } else { nil }
    }

    private mutating func expression() -> Operand? {
        guard var left = term() else { return nil }
        while let symbol = peekSymbol(), symbol == "+" || symbol == "-" {
            index += 1
            isCalculation = true
            echo += symbol == "+" ? " + " : " − "
            // `10% + 5` has no meaning: a percent is added to a percent or taken as a share of a number.
            guard let right = term(), !left.isPercent || right.isPercent else { return nil }
            let sharesOfLeft = right.isPercent && !left.isPercent
            let change: Decimal? = sharesOfLeft ? Arithmetic.multiply(left.value, right.value) : right.value
            guard let change, let value = symbol == "+" ? Arithmetic.add(left.value, change) : Arithmetic.subtract(left.value, change)
            else { return nil }
            left = Operand(value: value, isPercent: left.isPercent)
        }
        return left
    }

    private mutating func term() -> Operand? {
        guard var left = unary() else { return nil }
        while true {
            let isOf = if case .word(let word) = current { word.lowercased() == "of" } else { false }
            guard let symbol = isOf ? "*" : peekSymbol(), symbol == "*" || symbol == "/" else { return left }
            // `3 of 5` is not `3 × 5`: only a percent is taken "of" something.
            guard !isOf || left.isPercent else { return nil }
            index += 1
            isCalculation = true
            echo += isOf ? " of " : symbol == "*" ? " × " : " ÷ "
            guard let right = unary(),
                  let value = symbol == "*" ? Arithmetic.multiply(left.value, right.value) : Arithmetic.divide(left.value, right.value)
            else { return nil }
            left = Operand(value: value)
        }
    }

    private mutating func unary() -> Operand? {
        depth += 1
        defer { depth -= 1 }
        guard depth <= CommandCalculator.maximumDepth else { return nil }
        guard let symbol = peekSymbol(), symbol == "-" || symbol == "+" else { return power() }
        index += 1
        echo += symbol == "-" ? "−" : "+"
        guard var operand = unary() else { return nil }
        if symbol == "-" { operand.value.negate() }
        return operand
    }

    private mutating func power() -> Operand? {
        guard let base = percent() else { return nil }
        guard peekSymbol() == "^" else { return base }
        index += 1
        isCalculation = true
        echo += "^"
        guard let exponent = unary(), let value = Arithmetic.power(base.value, exponent.value) else { return nil }
        return Operand(value: value)
    }

    private mutating func percent() -> Operand? {
        let prefixed = peekSymbol() == "%"
        if prefixed { index += 1; echo += "%" }
        guard let operand = primary() else { return nil }
        let postfixed = !prefixed && peekSymbol() == "%"
        if postfixed { index += 1; echo += "%" }
        guard prefixed || postfixed else { return operand }
        guard let share = Arithmetic.divide(operand.value, 100) else { return nil }
        return Operand(value: share, isPercent: true)
    }

    private mutating func primary() -> Operand? {
        switch current {
        case .number(let value, let text, let prefixed):
            index += 1
            echo += text
            if prefixed { isCalculation = true }
            return Operand(value: value)
        case .symbol("("):
            index += 1
            echo += "("
            guard let inner = expression(), peekSymbol() == ")" else { return nil }
            index += 1
            echo += ")"
            return inner
        default:
            return nil
        }
    }
}

/// `Decimal` arithmetic that reports overflow, underflow and division by zero as nil instead of a NaN.
enum Arithmetic {
    private typealias Operation = (UnsafeMutablePointer<Decimal>, UnsafePointer<Decimal>, UnsafePointer<Decimal>,
                                   NSDecimalNumber.RoundingMode) -> NSDecimalNumber.CalculationError

    static func add(_ left: Decimal, _ right: Decimal) -> Decimal? { apply(NSDecimalAdd, left, right) }
    static func subtract(_ left: Decimal, _ right: Decimal) -> Decimal? { apply(NSDecimalSubtract, left, right) }
    static func multiply(_ left: Decimal, _ right: Decimal) -> Decimal? { apply(NSDecimalMultiply, left, right) }

    static func divide(_ left: Decimal, _ right: Decimal) -> Decimal? {
        guard !right.isZero else { return nil }
        return apply(NSDecimalDivide, left, right)
    }

    /// Integer exponents are exact; a fractional one goes through `Double` and needs a positive base.
    static func power(_ base: Decimal, _ exponent: Decimal) -> Decimal? {
        var exponentCopy = exponent
        var whole = Decimal()
        NSDecimalRound(&whole, &exponentCopy, 0, .plain)
        guard whole == exponent else {
            let result = pow(NSDecimalNumber(decimal: base).doubleValue, NSDecimalNumber(decimal: exponent).doubleValue)
            guard base > 0, result.isFinite, result < 1e100, result > 1e-100 else { return nil }
            return Decimal(result)
        }
        guard abs(exponent) <= Decimal(CommandCalculator.maximumIntegerExponent) else { return nil }
        let magnitude = NSDecimalNumber(decimal: abs(exponent)).intValue
        var baseCopy = base
        var result = Decimal()
        let error = NSDecimalPower(&result, &baseCopy, magnitude, .plain)
        guard error == .noError || error == .lossOfPrecision, !result.isNaN else { return nil }
        return exponent < 0 ? divide(1, result) : result
    }

    private static func apply(_ operation: Operation, _ left: Decimal, _ right: Decimal) -> Decimal? {
        var left = left, right = right, result = Decimal()
        let error = operation(&result, &left, &right, .plain)
        guard error == .noError || error == .lossOfPrecision, !result.isNaN else { return nil }
        return result
    }
}

// MARK: - Display

enum NumberDisplay {
    /// Below this, and at or above `largeLimit`, a result is shown in scientific notation.
    private static let smallExponent = -6
    private static let largeExponent = 15
    /// Integers are shown whole below 10^21; above it the digits past `Decimal`'s precision mean nothing.
    private static let exactIntegerExponent = 21
    private static let decimalDigits = 15
    /// `Measurement` converts through `Double`, whose last digits are noise (`1 ft` is 30.480000000000004 cm).
    private static let conversionDigits = 12

    static func echo(_ value: Decimal, locale: Locale) -> String {
        value.formatted(.number.locale(locale).precision(.fractionLength(0...CommandCalculator.maximumLiteralDigits)))
    }

    static func decimal(_ value: Decimal, locale: Locale, grouping: Bool) -> String {
        let style = Decimal.FormatStyle(locale: locale).grouping(grouping ? .automatic : .never)
        let magnitude = abs(value)
        var whole = Decimal(), copy = value
        NSDecimalRound(&whole, &copy, 0, .plain)
        if whole == value, magnitude < tenToThe(exactIntegerExponent) { return value.formatted(style.precision(.fractionLength(0))) }
        let significant = style.precision(.significantDigits(1...decimalDigits))
        if value.isZero || (magnitude >= tenToThe(smallExponent) && magnitude < tenToThe(largeExponent)) { return value.formatted(significant) }
        return value.formatted(significant.notation(.scientific))
    }

    /// A percent in the locale's pattern: `15%` in English, `%15` in Turkish.
    static func percent(_ percent: Decimal, locale: Locale, grouping: Bool) -> String {
        let number = decimal(percent, locale: locale, grouping: grouping)
        let signFirst = Decimal(1).formatted(.percent.locale(locale)).hasPrefix("%")
        return signFirst ? "%" + number : number + "%"
    }

    private static func tenToThe(_ exponent: Int) -> Decimal { Decimal(sign: .plus, exponent: exponent, significand: 1) }

    static func double(_ value: Double, locale: Locale, grouping: Bool) -> String {
        let style = FloatingPointFormatStyle<Double>(locale: locale).grouping(grouping ? .automatic : .never)
            .precision(.significantDigits(1...conversionDigits))
        let magnitude = abs(value)
        if value == 0 || (magnitude >= pow(10, Double(smallExponent)) && magnitude < pow(10, Double(largeExponent))) { return value.formatted(style) }
        return value.formatted(style.notation(.scientific))
    }
}
