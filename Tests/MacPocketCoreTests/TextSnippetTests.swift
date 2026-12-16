import Foundation
import Testing
@testable import MacPocketCore

private func snippet(_ trigger: String, _ expansion: String = "x", enabled: Bool = true, excluded: [String] = []) -> TextSnippet {
    TextSnippet(trigger: trigger, expansion: expansion, isEnabled: enabled, excludedApps: excluded)
}

/// Types `text` one character per key press and returns the matches, in order.
private func type(_ text: String, into buffer: inout TypingBuffer, matcher: TextSnippetMatcher) -> [TextSnippetMatch] {
    text.compactMap { buffer.handle(.text(String($0)), matcher: matcher) }
}

@Suite struct TextSnippetMatchingTests {
    @Test func theTriggerExpandsWhenItsLastCharacterIsTyped() {
        let mail = snippet(";mail")
        let matcher = TextSnippetMatcher(snippets: [mail])
        var buffer = TypingBuffer(capacity: matcher.longestTrigger)
        #expect(type("hello ;mai", into: &buffer, matcher: matcher).isEmpty)
        let match = buffer.handle(.text("l"), matcher: matcher)
        #expect(match == TextSnippetMatch(snippetID: mail.id, triggerLength: 5))
        #expect(buffer.characters.isEmpty, "the buffer starts over after a match")
    }

    @Test func theLongestTriggerEndingTheTextWins() {
        let short = snippet("il;")
        let long = snippet(";mail;")
        let matcher = TextSnippetMatcher(snippets: [short, long])
        var buffer = TypingBuffer(capacity: matcher.longestTrigger)
        #expect(type(";mail;", into: &buffer, matcher: matcher).map(\.snippetID) == [long.id])
        buffer.reset()
        #expect(type("fil;", into: &buffer, matcher: matcher).map(\.snippetID) == [short.id])
    }

    @Test func matchingIsCaseSensitive() {
        let lower = snippet(";adr")
        let matcher = TextSnippetMatcher(snippets: [lower])
        var buffer = TypingBuffer(capacity: matcher.longestTrigger)
        #expect(type(";ADR ;Adr", into: &buffer, matcher: matcher).isEmpty)
        #expect(type(" ;adr", into: &buffer, matcher: matcher).map(\.snippetID) == [lower.id])
    }

    @Test func turkishLettersAreDistinctAndNeverFolded() {
        let dotless = snippet(";ılık")
        let dotted = snippet(";İst")
        let soft = snippet("şğ;")
        let matcher = TextSnippetMatcher(snippets: [dotless, dotted, soft])
        var buffer = TypingBuffer(capacity: matcher.longestTrigger)
        #expect(type(";ilik ;Ist ;IST", into: &buffer, matcher: matcher).isEmpty, "i/ı and I/İ are different letters")
        #expect(type(";ılık", into: &buffer, matcher: matcher).map(\.snippetID) == [dotless.id])
        #expect(type(";İst", into: &buffer, matcher: matcher).map(\.snippetID) == [dotted.id])
        #expect(type("şğ;", into: &buffer, matcher: matcher).map(\.snippetID) == [soft.id])
    }

    @Test func aDecomposedLetterMatchesItsPrecomposedTrigger() {
        let precomposed = snippet(";\u{015F}a") // ş as one scalar
        let matcher = TextSnippetMatcher(snippets: [precomposed])
        var buffer = TypingBuffer(capacity: matcher.longestTrigger)
        #expect(buffer.handle(.text(";s"), matcher: matcher) == nil)
        #expect(buffer.handle(.text("\u{0327}"), matcher: matcher) == nil, "a combining cedilla joins the s before it")
        #expect(buffer.characters.count == 2)
        #expect(buffer.handle(.text("a"), matcher: matcher)?.triggerLength == 3)
    }

    @Test func backspaceRemovesTheLastCharacter() {
        let mail = snippet(";mail")
        let matcher = TextSnippetMatcher(snippets: [mail])
        var buffer = TypingBuffer(capacity: matcher.longestTrigger)
        #expect(type(";maxx", into: &buffer, matcher: matcher).isEmpty)
        _ = buffer.handle(.backspace, matcher: matcher)
        _ = buffer.handle(.backspace, matcher: matcher)
        #expect(type("il", into: &buffer, matcher: matcher).map(\.snippetID) == [mail.id])
        var empty = TypingBuffer(capacity: 4)
        #expect(empty.handle(.backspace, matcher: matcher) == nil, "backspace on an empty buffer is harmless")
    }

    @Test func aBoundaryForgetsWhatWasTyped() {
        let mail = snippet(";mail")
        let matcher = TextSnippetMatcher(snippets: [mail])
        var buffer = TypingBuffer(capacity: matcher.longestTrigger)
        #expect(type(";ma", into: &buffer, matcher: matcher).isEmpty)
        _ = buffer.handle(.boundary, matcher: matcher)
        #expect(type("il", into: &buffer, matcher: matcher).isEmpty, "a click or arrow key between the halves")
    }

    @Test func theBufferKeepsOnlyTheLongestTriggerLength() {
        let matcher = TextSnippetMatcher(snippets: [snippet(";ab"), snippet(";abcd")])
        var buffer = TypingBuffer(capacity: matcher.longestTrigger)
        _ = type(String(repeating: "x", count: 100), into: &buffer, matcher: matcher)
        #expect(buffer.characters.count == 5)
    }

    @Test func excludedSnippetsLeaveTheMatchToShorterOnes() {
        let long = snippet(";sig;")
        let short = snippet("g;")
        let matcher = TextSnippetMatcher(snippets: [long, short])
        var buffer = TypingBuffer(capacity: matcher.longestTrigger)
        let matches = ";sig;".compactMap { buffer.handle(.text(String($0)), matcher: matcher, isAllowed: { $0 != long.id }) }
        #expect(matches.map(\.snippetID) == [short.id])
    }

    @Test func controlAndFunctionKeyCharactersAreBoundaries() {
        #expect(TypedInput.classify("\u{1B}") == .boundary, "Escape")
        #expect(TypedInput.classify("\u{F700}") == .boundary, "an arrow key's private-use character")
        #expect(TypedInput.classify("\u{7F}") == .boundary, "forward delete")
        #expect(TypedInput.classify("a") == .text("a"))
        #expect(TypedInput.classify("\r") == .text("\r"), "Return is typed text; no trigger contains it")
        #expect(TypedInput.classify("ğ") == .text("ğ"))
    }
}

@Suite struct TextSnippetValidationTests {
    @Test func triggersNeedTwoCharactersAndNoWhitespace() {
        #expect(TextSnippetValidation.triggerIssues(";").contains(.triggerTooShort))
        #expect(TextSnippetValidation.triggerIssues(";m").isEmpty)
        #expect(TextSnippetValidation.triggerIssues("; m").contains(.triggerHasWhitespace))
        #expect(TextSnippetValidation.triggerIssues(";m\n").contains(.triggerHasWhitespace))
        #expect(TextSnippetValidation.triggerIssues(String(repeating: "x", count: 33)).contains(.triggerTooLong))
    }

    @Test func aTriggerOfOnlyLettersIsAWarningNotAnError() {
        let issues = TextSnippetValidation.triggerIssues("adres")
        #expect(issues == [.looksLikeWord])
        #expect(issues.allSatisfy { !$0.isError })
        #expect(TextSnippetValidation.triggerIssues("ğüşİ") == [.looksLikeWord], "Turkish letters are letters")
        #expect(TextSnippetValidation.triggerIssues(";adres").isEmpty)
    }

    @Test func duplicateTriggersAreErrorsOnBoth() {
        let first = snippet(";mail")
        let second = snippet(";mail")
        let issues = TextSnippetValidation.issues(in: [first, second])
        #expect(issues[first.id] == [.duplicate(of: second.id)])
        #expect(issues[second.id] == [.duplicate(of: first.id)])
        #expect(TextSnippetValidation.expandable([first, second]).isEmpty)
    }

    @Test func aDisabledTwinDoesNotBlockTheEnabledSnippet() {
        let enabled = snippet(";mail")
        let disabled = snippet(";mail", enabled: false)
        let issues = TextSnippetValidation.issues(in: [enabled, disabled])
        #expect(issues[enabled.id] == nil)
        #expect(issues[disabled.id] == [.duplicate(of: enabled.id)], "turning it on would conflict")
        #expect(TextSnippetValidation.expandable([enabled, disabled]).map(\.id) == [enabled.id])
    }

    @Test func aTriggerThatFiresInsideAnotherBlocksBoth() {
        let short = snippet(";m")
        let long = snippet(";mail")
        let issues = TextSnippetValidation.issues(in: [short, long])
        #expect(issues[short.id] == [.overlaps(with: long.id)])
        #expect(issues[long.id] == [.overlaps(with: short.id)])
        #expect(TextSnippetValidation.expandable([short, long]).isEmpty)
        let infix = snippet("ai")
        #expect(TextSnippetValidation.issues(in: [infix, long])[long.id] == [.overlaps(with: infix.id)], "inside, not only a prefix")
    }

    @Test func aSuffixDoesNotBlockTheLongerTrigger() {
        let short = snippet("il;")
        let long = snippet(";mail;")
        #expect(TextSnippetValidation.issues(in: [short, long]).isEmpty)
        #expect(TextSnippetValidation.expandable([short, long]).count == 2)
    }

    @Test func aDisabledSnippetBlocksNothing() {
        let short = snippet(";m", enabled: false)
        let long = snippet(";mail")
        #expect(TextSnippetValidation.issues(in: [short, long]).isEmpty)
        #expect(TextSnippetValidation.expandable([short, long]).map(\.id) == [long.id])
    }

    @Test func emptyExpansionIsAnError() {
        let empty = snippet(";x1", "")
        #expect(TextSnippetValidation.issues(of: empty, in: []) == [.emptyExpansion])
    }

    @Test func caseVariantsAreDifferentTriggers() {
        #expect(TextSnippetValidation.issues(in: [snippet(";Mail"), snippet(";mail")]).isEmpty)
    }

    @Test func aLargeLibraryChecksQuickly() {
        let library = (0..<TextSnippetValidation.maximumSnippetCount).map { snippet(";s\($0)x") }
        let start = Date()
        _ = TextSnippetValidation.expandable(library)
        #expect(Date().timeIntervalSince(start) < 2, "linear in the library, not quadratic")
    }
}

@Suite struct TextSnippetTemplateTests {
    private let noon = Date(timeIntervalSince1970: 1_797_250_500) // 2026-12-14 12:15 UTC
    private let utc = TimeZone(identifier: "UTC") ?? .gmt

    private func context(_ locale: String, clipboard: String? = nil) -> TextSnippetTemplate.Context {
        .init(date: noon, locale: Locale(identifier: locale), timeZone: utc, clipboard: clipboard)
    }

    @Test func dateFollowsTheLocaleAndTimeIsTwentyFourHour() {
        #expect(TextSnippetTemplate.render("{date}", context: context("tr")).text == "14.12.2026")
        #expect(TextSnippetTemplate.render("{date}", context: context("en_US")).text == "12/14/2026")
        let evening = TextSnippetTemplate.Context(date: noon.addingTimeInterval(5 * 3600 - 10 * 60), locale: Locale(identifier: "en_US"), timeZone: utc)
        #expect(TextSnippetTemplate.render("{time}", context: evening).text == "17:05")
        let istanbul = TextSnippetTemplate.Context(date: noon, locale: Locale(identifier: "tr"), timeZone: TimeZone(identifier: "Europe/Istanbul") ?? utc)
        #expect(TextSnippetTemplate.render("{time}", context: istanbul).text == "15:15", "the time zone is applied")
    }

    @Test func cursorMarksTheCaretFromTheEnd() {
        let rendered = TextSnippetTemplate.render("Merhaba {cursor},\nİyi çalışmalar", context: context("tr"))
        #expect(rendered.text == "Merhaba ,\nİyi çalışmalar")
        #expect(rendered.caretOffsetFromEnd == ",\nİyi çalışmalar".count)
        #expect(TextSnippetTemplate.render("no caret", context: context("tr")).caretOffsetFromEnd == 0)
        #expect(TextSnippetTemplate.render("end{cursor}", context: context("tr")).caretOffsetFromEnd == 0)
    }

    @Test func onlyTheFirstCursorCounts() {
        let rendered = TextSnippetTemplate.render("a{cursor}b{cursor}c", context: context("tr"))
        #expect(rendered.text == "abc")
        #expect(rendered.caretOffsetFromEnd == 2)
    }

    @Test func cursorOffsetCountsPlaceholderValuesAndLineBreaks() {
        let rendered = TextSnippetTemplate.render("{cursor}\r\n{clipboard}", context: context("tr", clipboard: "şğ\r\nü"))
        #expect(rendered.text == "\nşğ\nü")
        #expect(rendered.caretOffsetFromEnd == 5)
    }

    @Test func clipboardIsInsertedAsWritten() {
        let rendered = TextSnippetTemplate.render("[{clipboard}]", context: context("tr", clipboard: "{date} {cursor}"))
        #expect(rendered.text == "[{date} {cursor}]")
        #expect(rendered.caretOffsetFromEnd == 0)
        #expect(TextSnippetTemplate.render("[{clipboard}]", context: context("tr")).text == "[]")
    }

    @Test func unknownBracesStay() {
        #expect(TextSnippetTemplate.render("{name} {{date}} {", context: context("tr")).text == "{name} {14.12.2026} {")
    }

    @Test func clipboardIsReadOnlyWhenUsed() {
        #expect(TextSnippetTemplate.usesClipboard("x {clipboard}"))
        #expect(!TextSnippetTemplate.usesClipboard("x {date}"))
    }
}

@Suite struct TextSnippetStoreTests {
    private func temporaryStore() -> TextSnippetStore {
        TextSnippetStore(url: FileManager.default.temporaryDirectory
            .appending(path: "text-snippets-\(UUID().uuidString)", directoryHint: .isDirectory)
            .appending(path: TextSnippetStore.fileName))
    }

    @Test func savedSnippetsLoadBackUnchanged() throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.url.deletingLastPathComponent()) }
        #expect(try store.load().isEmpty, "no file yet is an empty library")
        let library = [
            TextSnippet(trigger: ";adr", expansion: "Çiçek Sk. 5\nİstanbul {cursor}", title: "Adres", isEnabled: true,
                        excludedApps: ["com.apple.Terminal"], useCount: 3, lastUsed: Date(timeIntervalSince1970: 1_797_166_500)),
            TextSnippet(trigger: ";ığ", expansion: "ş", isEnabled: false),
        ]
        try store.save(library)
        #expect(try store.load() == library)
    }

    @Test func aLibraryAtEveryLimitSavesAndLoadsBack() throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.url.deletingLastPathComponent()) }
        // The most snippets, each with the longest expansion in two-byte characters and the longest trigger.
        let expansion = String(repeating: "ş", count: TextSnippetValidation.maximumExpansionLength)
        let library = (0..<TextSnippetValidation.maximumSnippetCount).map { index in
            TextSnippet(trigger: ";" + String(format: "%031d", index), expansion: expansion, title: "İş \(index)",
                        excludedApps: ["com.example.editor"], useCount: 1, lastUsed: Date(timeIntervalSince1970: 1_797_166_500))
        }
        try store.save(library)
        #expect(try store.load() == library)
    }

    @Test func savingWhatLoadingWouldRefuseLeavesTheFileAlone() throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.url.deletingLastPathComponent()) }
        let saved = [TextSnippet(trigger: ";a", expansion: "x")]
        try store.save(saved)
        let tooMany = (0...TextSnippetValidation.maximumSnippetCount).map { TextSnippet(trigger: ";t\($0)", expansion: "x") }
        #expect(throws: TextSnippetStoreError.tooManySnippets) { try store.save(tooMany) }
        // Characters past two UTF-8 bytes, which the file limit does not budget for at full length.
        let wide = String(repeating: "𝄞", count: TextSnippetValidation.maximumExpansionLength)
        let tooLarge = (0..<TextSnippetValidation.maximumSnippetCount).map { TextSnippet(trigger: ";w\($0)", expansion: wide) }
        #expect(throws: TextSnippetStoreError.tooLarge) { try store.save(tooLarge) }
        #expect(try store.load() == saved)
    }

    @Test func anUnreadableFileIsReportedAndMovedAsideNotOverwritten() throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: store.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: store.url)
        #expect(throws: TextSnippetStoreError.unreadable) { try store.load() }
        let aside = try store.moveAside(now: Date(timeIntervalSince1970: 100))
        #expect(try Data(contentsOf: aside) == Data("not json".utf8))
        #expect(try store.load().isEmpty)
    }

    @Test func aNewerFormatIsRefusedByVersion() {
        let data = Data(#"{"version": 9, "snippets": []}"#.utf8)
        #expect(throws: TextSnippetStoreError.unsupportedVersion(9)) { try TextSnippetStore.decode(data) }
        #expect(TextSnippetStoreError.unsupportedVersion(9).isNewerVersion)
        #expect(!TextSnippetStoreError.unsupportedVersion(0).isNewerVersion)
    }

    @Test func aHandWrittenFileNeedsOnlyTriggerAndExpansion() throws {
        let data = Data(#"{"version": 1, "snippets": [{"trigger": ";tel", "expansion": "0212"}]}"#.utf8)
        let snippets = try TextSnippetStore.decode(data)
        #expect(snippets.count == 1)
        #expect(snippets[0].isEnabled && snippets[0].useCount == 0 && snippets[0].title.isEmpty)
    }

    @Test func importAddsNewTriggersAndKeepsExistingOnes() {
        let existing = TextSnippet(trigger: ";mail", expansion: "a@b.c", useCount: 7)
        let imported = [TextSnippet(trigger: ";mail", expansion: "other"), TextSnippet(trigger: ";tel", expansion: "0212", useCount: 4)]
        let result = TextSnippetImport.merge(imported, into: [existing])
        #expect(result.added == 1 && result.existing == 1 && result.overLimit == 0)
        #expect(result.library.map(\.trigger) == [";mail", ";tel"])
        #expect(result.library[0] == existing)
        #expect(result.library[1].useCount == 0, "usage is this Mac's own")
        #expect(result.library[1].id != imported[1].id)
    }

    @Test func importStopsAtTheLibraryLimitAndSaysSo() {
        let full = (0..<TextSnippetValidation.maximumSnippetCount).map { snippet(";f\($0)x") }
        let result = TextSnippetImport.merge([snippet(";new"), snippet(";f1x")], into: full)
        #expect(result.added == 0 && result.existing == 1 && result.overLimit == 1)
    }

    @Test func exportedDataImportsBack() throws {
        let library = [TextSnippet(trigger: ";x1", expansion: "{date}")]
        #expect(try TextSnippetStore.decode(TextSnippetStore.encode(library)) == library)
    }
}

@Suite struct TextSnippetPolicyTests {
    @Test func passwordManagersAndExcludedAppsNeverExpand() {
        var settings = TextSnippetSettings()
        settings.excludedApps = ["com.apple.Terminal"]
        let mail = snippet(";mail", excluded: ["com.apple.mail"])
        #expect(TextSnippetPolicy.allows(mail, in: "com.apple.TextEdit", settings: settings))
        #expect(!TextSnippetPolicy.allows(mail, in: "com.apple.Terminal", settings: settings))
        #expect(!TextSnippetPolicy.allows(mail, in: "com.apple.mail", settings: settings))
        #expect(!TextSnippetPolicy.allows(mail, in: "com.apple.Passwords", settings: settings))
        #expect(!TextSnippetPolicy.allows(snippet(";off", enabled: false), in: "com.apple.TextEdit", settings: settings))
    }

    @Test func settingsStartOffAndSurviveAMissingKey() throws {
        #expect(!TextSnippetSettings().enabled)
        let suite = "MacPocket.textSnippets.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(TextSnippetSettings.load(from: defaults) == TextSnippetSettings())
        defaults.set(Data(#"{"enabled": true}"#.utf8), forKey: TextSnippetSettings.storageKey)
        let loaded = TextSnippetSettings.load(from: defaults)
        #expect(loaded.enabled && loaded.excludedApps.isEmpty)
    }
}

@Suite struct TextSnippetStatusTests {
    @Test func theTapIsWantedOnlyWhenItCanExpandSomething() {
        #expect(TextSnippetStatus.wantsTap(moduleRunning: true, enabled: true, hasExpandableSnippets: true, trusted: true))
        #expect(!TextSnippetStatus.wantsTap(moduleRunning: true, enabled: true, hasExpandableSnippets: false, trusted: true))
        #expect(!TextSnippetStatus.wantsTap(moduleRunning: true, enabled: false, hasExpandableSnippets: true, trusted: true))
        #expect(!TextSnippetStatus.wantsTap(moduleRunning: false, enabled: true, hasExpandableSnippets: true, trusted: true))
        #expect(!TextSnippetStatus.wantsTap(moduleRunning: true, enabled: true, hasExpandableSnippets: true, trusted: false))
    }

    @Test func statusNamesTheFirstMissingPiece() {
        #expect(TextSnippetStatus(moduleRunning: false, enabled: true, hasExpandableSnippets: true, trusted: true, tapInstalled: true) == .moduleOff)
        #expect(TextSnippetStatus(moduleRunning: true, enabled: false, hasExpandableSnippets: true, trusted: true, tapInstalled: false) == .off)
        #expect(TextSnippetStatus(moduleRunning: true, enabled: true, hasExpandableSnippets: false, trusted: false, tapInstalled: false) == .noSnippets)
        #expect(TextSnippetStatus(moduleRunning: true, enabled: true, hasExpandableSnippets: true, trusted: false, tapInstalled: true) == .needsPermission)
        #expect(TextSnippetStatus(moduleRunning: true, enabled: true, hasExpandableSnippets: true, trusted: true, tapInstalled: false) == .tapFailed)
        #expect(TextSnippetStatus(moduleRunning: true, enabled: true, hasExpandableSnippets: true, trusted: true, tapInstalled: true) == .active)
    }
}

@Suite struct TextSnippetTesterTests {
    private let context = TextSnippetTemplate.Context(date: Date(timeIntervalSince1970: 0), locale: Locale(identifier: "tr"),
                                                      timeZone: TimeZone(identifier: "UTC") ?? .gmt)

    @Test func aTriggerTypedAtTheEndExpandsWithTheCaretAtCursor() throws {
        let sign = snippet(";imza", "Saygılarımla,\n{cursor}\nDoğancan")
        let matcher = TextSnippetMatcher(snippets: [sign])
        let result = try #require(TextSnippetTester.expand(old: "Merhaba ;imz", new: "Merhaba ;imza", snippets: [sign],
                                                           matcher: matcher, context: context))
        #expect(result.text == "Merhaba Saygılarımla,\n\nDoğancan")
        #expect(result.caret == "Merhaba Saygılarımla,\n".count)
    }

    @Test func editsThatAreNotTypingAtTheEndDoNothing() {
        let mail = snippet(";mail", "a@b.c")
        let matcher = TextSnippetMatcher(snippets: [mail])
        #expect(TextSnippetTester.expand(old: ";mail x", new: ";mail", snippets: [mail], matcher: matcher, context: context) == nil,
                "deleting back to a trigger is not typing it")
        #expect(TextSnippetTester.expand(old: "x", new: ";mailx", snippets: [mail], matcher: matcher, context: context) == nil)
    }
}
