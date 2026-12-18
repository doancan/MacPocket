import Foundation

public struct RegexTesterOptions: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let caseInsensitive = RegexTesterOptions(rawValue: 1 << 0)
    /// `^` and `$` match at the start and end of every line.
    public static let linesAnchored = RegexTesterOptions(rawValue: 1 << 1)
    /// `.` matches a line break too.
    public static let dotMatchesNewlines = RegexTesterOptions(rawValue: 1 << 2)

    var foundation: NSRegularExpression.Options {
        var options: NSRegularExpression.Options = []
        if contains(.caseInsensitive) { options.insert(.caseInsensitive) }
        if contains(.linesAnchored) { options.insert(.anchorsMatchLines) }
        if contains(.dotMatchesNewlines) { options.insert(.dotMatchesLineSeparators) }
        return options
    }
}

/// One capture group of a match; `text` is nil when the group took no part in it.
public struct RegexGroup: Sendable, Equatable {
    public let index: Int
    public let name: String?
    public let text: String?
}

public struct RegexMatch: Sendable, Equatable {
    public let text: String
    /// 1-based, counted in characters as they are shown.
    public let line: Int
    public let column: Int
    public let groups: [RegexGroup]
}

public struct RegexReport: Sendable, Equatable {
    public let matches: [RegexMatch]
    /// More matches exist than `RegexTester.maximumMatches`.
    public let stoppedEarly: Bool
    /// The pattern ran past the time limit, as a pattern with nested repetition can; the matches found until then
    /// are kept.
    public let timedOut: Bool
}

public enum RegexTesterError: Error, Equatable, LocalizedError {
    case emptyPattern, patternTooLong, textTooLarge, invalidPattern

    public var errorDescription: String? {
        switch self {
        case .emptyPattern: String(localized: "Önce bir düzenli ifade yaz.")
        case .patternTooLong: String(localized: "Düzenli ifade en fazla \(RegexTester.maximumPatternLength) karakter olabilir.")
        case .textTooLarge: String(localized: "Girdi en fazla 256 KiB olabilir. Daha küçük bir metin kullan.")
        case .invalidPattern: String(localized: "Düzenli ifade okunamadı. Parantezleri, köşeli parantezleri ve \\ kaçışlarını kontrol et.")
        }
    }
}

/// Runs a regular expression over a text with bounds on everything that could grow: the pattern, the text, the
/// number of matches and the time. Nested repetition such as `(a+)+$` can take exponential time; the match loop
/// reports progress, so it is stopped at the time limit rather than left spinning.
public enum RegexTester {
    public static let maximumPatternLength = 2_048
    public static let maximumMatches = 1_000
    public static let defaultTimeLimit: Duration = .seconds(1)

    public static func evaluate(pattern: String, in text: String, options: RegexTesterOptions,
                                timeLimit: Duration = defaultTimeLimit) throws(RegexTesterError) -> RegexReport {
        guard !pattern.isEmpty else { throw .emptyPattern }
        guard pattern.count <= maximumPatternLength else { throw .patternTooLong }
        guard text.utf8.count <= PracticalTools.maximumInputBytes else { throw .textTooLarge }
        let regex: NSRegularExpression
        do {
            regex = try NSRegularExpression(pattern: pattern, options: options.foundation)
        } catch {
            throw .invalidPattern
        }
        let names = groupNames(in: pattern)
        let deadline = ContinuousClock.now + timeLimit
        var found: [NSTextCheckingResult] = []
        var stoppedEarly = false, timedOut = false
        let whole = NSRange(text.startIndex..., in: text)
        regex.enumerateMatches(in: text, options: [.reportProgress], range: whole) { result, _, stop in
            if ContinuousClock.now >= deadline {
                timedOut = true
                stop.pointee = true
                return
            }
            guard let result else { return }
            guard found.count < maximumMatches else {
                stoppedEarly = true
                stop.pointee = true
                return
            }
            found.append(result)
        }
        return RegexReport(matches: describe(found, in: text, groupCount: regex.numberOfCaptureGroups, names: names),
                           stoppedEarly: stoppedEarly, timedOut: timedOut)
    }

    /// Positions are worked out in one pass over the text, in match order.
    private static func describe(_ results: [NSTextCheckingResult], in text: String, groupCount: Int, names: [Int: String]) -> [RegexMatch] {
        var line = 1
        var lineStart = text.startIndex
        var cursor = text.startIndex
        return results.compactMap { result in
            guard let range = Range(result.range, in: text) else { return nil }
            for index in text[cursor..<range.lowerBound].indices where text[index] == "\n" {
                line += 1
                lineStart = text.index(after: index)
            }
            cursor = range.lowerBound
            let groups = (0..<groupCount).map { offset -> RegexGroup in
                let number = offset + 1
                let text = Range(result.range(at: number), in: text).map { String(text[$0]) }
                return RegexGroup(index: number, name: names[number], text: text)
            }
            return RegexMatch(text: String(text[range]), line: line, column: text.distance(from: lineStart, to: range.lowerBound) + 1,
                              groups: groups)
        }
    }

    /// Capture group numbers of named groups, `(?<name>…)`, counted the way ICU numbers groups: every `(` that is not
    /// escaped, not inside a character class and not followed by `?` opens one, and so does `(?<name>`.
    static func groupNames(in pattern: String) -> [Int: String] {
        let characters = Array(pattern)
        var names: [Int: String] = [:]
        var number = 0, index = 0, inClass = false
        while index < characters.count {
            let character = characters[index]
            if character == "\\" { index += 2; continue }
            if inClass { if character == "]" { inClass = false }; index += 1; continue }
            if character == "[" { inClass = true; index += 1; continue }
            guard character == "(" else { index += 1; continue }
            let next = index + 1 < characters.count ? characters[index + 1] : nil
            if next != "?" {
                number += 1
            } else if index + 3 < characters.count, characters[index + 2] == "<", characters[index + 3] != "=", characters[index + 3] != "!" {
                number += 1
                let nameStart = index + 3
                if let close = characters[nameStart...].firstIndex(of: ">") { names[number] = String(characters[nameStart..<close]) }
            }
            index += 1
        }
        return names
    }
}
