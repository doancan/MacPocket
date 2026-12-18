import Foundation
import Testing
@testable import MacPocketCore

struct RegexTesterTests {
    @Test func matchesCarryTheirPositionAndGroups() throws {
        let report = try RegexTester.evaluate(pattern: #"(?<user>\w+)@(\w+)\.com"#, in: "ali@örnek.com\nveli@test.com", options: [])
        #expect(report.matches.count == 2)
        let first = try #require(report.matches.first)
        #expect(first.text == "ali@örnek.com")
        #expect(first.line == 1 && first.column == 1)
        #expect(first.groups == [RegexGroup(index: 1, name: "user", text: "ali"), RegexGroup(index: 2, name: nil, text: "örnek")])
        let second = try #require(report.matches.last)
        #expect(second.line == 2 && second.column == 1)
        #expect(!report.stoppedEarly && !report.timedOut)
    }

    @Test func namedGroupsAreNumberedLikeICU() {
        #expect(RegexTester.groupNames(in: #"(?:x)(?<a>y)(?=z)\((?<b>[(]w)(?<!q)(v)"#) == [1: "a", 2: "b"])
    }

    @Test func aGroupThatTookNoPartIsReportedAsSuch() throws {
        let report = try RegexTester.evaluate(pattern: "a(b)?c", in: "ac", options: [])
        #expect(report.matches.first?.groups == [RegexGroup(index: 1, name: nil, text: nil)])
    }

    @Test func optionsChangeWhatMatches() throws {
        #expect(try RegexTester.evaluate(pattern: "^İZMİR$", in: "izmir", options: []).matches.isEmpty)
        #expect(try RegexTester.evaluate(pattern: "^izmir$", in: "IZMIR", options: [.caseInsensitive]).matches.count == 1)
        #expect(try RegexTester.evaluate(pattern: "^b$", in: "a\nb", options: []).matches.isEmpty)
        #expect(try RegexTester.evaluate(pattern: "^b$", in: "a\nb", options: [.linesAnchored]).matches.count == 1)
        #expect(try RegexTester.evaluate(pattern: "a.b", in: "a\nb", options: [.dotMatchesNewlines]).matches.count == 1)
    }

    @Test func aCatastrophicPatternIsStoppedAtTheTimeLimit() throws {
        let start = ContinuousClock.now
        let report = try RegexTester.evaluate(pattern: "(a+)+$", in: String(repeating: "a", count: 48) + "b", options: [],
                                              timeLimit: .milliseconds(200))
        #expect(report.timedOut)
        #expect(ContinuousClock.now - start < .seconds(2))
    }

    @Test func theMatchListIsCapped() throws {
        let report = try RegexTester.evaluate(pattern: ".", in: String(repeating: "x", count: RegexTester.maximumMatches + 50), options: [])
        #expect(report.matches.count == RegexTester.maximumMatches)
        #expect(report.stoppedEarly)
    }

    @Test func badInputIsExplained() {
        #expect(throws: RegexTesterError.emptyPattern) { try RegexTester.evaluate(pattern: "", in: "x", options: []) }
        #expect(throws: RegexTesterError.patternTooLong) {
            try RegexTester.evaluate(pattern: String(repeating: "a", count: RegexTester.maximumPatternLength + 1), in: "x", options: [])
        }
        #expect(throws: RegexTesterError.textTooLarge) {
            try RegexTester.evaluate(pattern: "a", in: String(repeating: "a", count: PracticalTools.maximumInputBytes + 1), options: [])
        }
        #expect(throws: RegexTesterError.invalidPattern) { try RegexTester.evaluate(pattern: "(a", in: "a", options: []) }
    }
}
