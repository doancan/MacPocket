import Foundation
import MacPocketCore
@testable import MacPocketGhostty
import Testing

/// A hand-written config with comments, an old key name, a contradiction and shortcuts.
let sampleConfig = """
# Tema
theme = Catppuccin Mocha
background-opacity = 0.94
background-blur-radius = 20

# Yazı Tipi
font-family = JetBrainsMono Nerd Font
font-size = 13.5
shell-integration-features = cursor,sudo,no-cursor
scrollback-limit = 100000
copy-on-select = clipboard
background=#1e1e2e

# Kısayollar
keybind = cmd+shift+d=new_split:right
keybind = cmd+d=new_split:down
"""

@Suite struct GhosttyConfigDocumentTests {
    @Test(arguments: [sampleConfig, sampleConfig + "\n", "", "\n\n", "a = 1\r\nb = 2\r\n", "  x=1  \n\t# c"])
    func textComesBackUnchanged(_ text: String) {
        #expect(GhosttyConfigDocument(text: text).text == text)
    }

    @Test func changingOneSettingTouchesOnlyItsLine() {
        var document = GhosttyConfigDocument(text: sampleConfig)
        document.set("font-size", to: "15")
        #expect(document.text == sampleConfig.replacingOccurrences(of: "13.5", with: "15"))
        document.set("background", to: "#000000")
        #expect(document.text.contains("\nbackground=#000000\n"))
    }

    @Test func anOldNameIsReadAndWrittenAsTheSameSetting() {
        var document = GhosttyConfigDocument(text: sampleConfig)
        #expect(document.value("scrollback-limit-bytes") == "100000")
        document.set("scrollback-limit-bytes", to: "5")
        #expect(document.text.contains("scrollback-limit = 5"))
        #expect(!document.text.contains("scrollback-limit-bytes"))
    }

    @Test func theLastLineWinsAndAnEmptyValueResets() {
        #expect(GhosttyConfigDocument(text: "a = 1\na = 2").value("a") == "2")
        #expect(GhosttyConfigDocument(text: "a = 1\na =").value("a") == nil)
        #expect(GhosttyConfigDocument(text: "f = x\nf =\nf = y\nf = z").values("f") == ["y", "z"])
    }

    @Test func quotesAreStrippedAndAddedOnlyWhenNeeded() {
        #expect(GhosttyConfigDocument(text: "title = \"a # b\"").value("title") == "a # b")
        #expect(GhosttyConfigDocument.quoted("JetBrains Mono") == "JetBrains Mono")
        #expect(GhosttyConfigDocument.quoted(" x") == "\" x\"")
        #expect(GhosttyConfigDocument.quoted("a\nkeybind = clear") == "a keybind = clear")
    }

    @Test func aNewSettingJoinsItsNeighbours() {
        var document = GhosttyConfigDocument(text: "font-size = 12\n\nlink-url = true\n")
        document.set("font-thicken", to: "true", near: ["font-size"])
        #expect(document.text == "font-size = 12\nfont-thicken = true\n\nlink-url = true\n")
        var empty = GhosttyConfigDocument()
        empty.set("a", to: "1")
        #expect(empty.text == "a = 1\n")
    }

    @Test func repeatedValuesAreReplacedInPlace() {
        var document = GhosttyConfigDocument(text: "font-family = A\nx = 1\nfont-family = B\n")
        document.setValues("font-family", to: ["C", "B"])
        #expect(document.text == "font-family = C\nfont-family = B\nx = 1\n")
    }
}

@Suite struct GhosttyKeybindTests {
    @Test func partsAreRead() throws {
        let bind = try #require(GhosttyKeybind("global:unconsumed:cmd+shift+d=new_split:right"))
        #expect(bind.prefixes == [.global, .unconsumed])
        #expect(bind.trigger == "cmd+shift+d")
        #expect(bind.actionName == "new_split")
        #expect(bind.parameter == "right")
        #expect(bind.text == "global:unconsumed:cmd+shift+d=new_split:right")
        #expect(bind.displayTrigger == "⇧⌘D")
    }

    @Test(arguments: [("super+==increase_font_size:1", "super+=", "⌘="), ("super++=increase_font_size:1", "super++", "⌘+"),
                      ("ctrl+a>n=new_window", "ctrl+a>n", "⌃A  N"), ("super+digit_1=goto_tab:1", "super+digit_1", "⌘1")])
    func unusualKeysAreRead(_ text: String, _ trigger: String, _ shown: String) throws {
        let bind = try #require(GhosttyKeybind(text))
        #expect(bind.trigger == trigger)
        #expect(bind.displayTrigger == shown)
        #expect(bind.text == text)
    }

    @Test func aliasesAndOrderDoNotMatter() throws {
        let a = try #require(GhosttyKeybind("cmd+shift+d=x")), b = try #require(GhosttyKeybind("shift+super+D=y"))
        #expect(a.normalizedTrigger == b.normalizedTrigger)
        let table = try #require(GhosttyKeybind("vim/j=scroll_page_down"))
        #expect(table.table == "vim")
        #expect(table.displayTrigger == "J")
    }

    @Test func aChainStaysWithItsBinding() throws {
        var document = GhosttyConfigDocument(text: "keybind = ctrl+a=new_window\nkeybind = chain=goto_split:left\nkeybind = ctrl+b=new_tab\n")
        let binds = document.keybinds
        #expect(binds.map(\.chained) == [["goto_split:left"], []])
        document.removeKeybind(try #require(binds.first))
        #expect(document.text == "keybind = ctrl+b=new_tab\n")
    }

    @Test func clearDropsEarlierBindings() {
        #expect(GhosttyConfigDocument(text: "keybind = a=b\nkeybind = clear\nkeybind = c=d").keybinds.map(\.trigger) == ["c"])
    }

    @Test func recordedKeysUseGhosttysNames() {
        let typed: (UInt16) -> String? = { $0 == 2 ? "d" : nil }
        #expect(GhosttyKeyNaming.trigger(for: KeyCombo(keyCode: 2, modifiers: [.command, .shift]), character: typed) == "shift+cmd+d")
        #expect(GhosttyKeyNaming.trigger(for: KeyCombo(keyCode: 123, modifiers: .control), character: typed) == "ctrl+arrow_left")
        #expect(GhosttyKeyNaming.trigger(for: KeyCombo(keyCode: 200, modifiers: .control), character: typed) == nil)
    }
}

@Suite struct GhosttyAdvisorTests {
    private let context = GhosttyAdvisor.Context(options: ["background-blur", "scrollback-limit-bytes"], themes: ["Catppuccin Mocha"], fonts: ["jetbrainsmono nerd font"])

    @Test func theSamplesProblemsAreFoundAndFixed() {
        var document = GhosttyConfigDocument(text: sampleConfig)
        let problems = GhosttyAdvisor.findings(in: document, context: context).filter { !$0.isSuggestion }
        #expect(problems.map(\.kind) == [.smallScrollback(bytes: 100_000), .contradictoryFeatures(key: "shell-integration-features", feature: "cursor", wins: "no-cursor"),
                                         .oldName(key: "background-blur-radius", new: "background-blur"), .oldName(key: "scrollback-limit", new: "scrollback-limit-bytes")])
        for problem in problems { GhosttyAdvisor.fix(problem, in: &document, options: context.options) }
        #expect(GhosttyAdvisor.findings(in: document, context: context).filter { !$0.isSuggestion }.isEmpty)
        #expect(document.value("shell-integration-features") == "sudo,no-cursor")
        #expect(document.value("scrollback-limit-bytes") == nil)
        #expect(document.text.contains("background-blur = 20"))
        #expect(document.text.contains("# Kısayollar"))
    }

    @Test func missingThemesFontsAndRepeatsAreNamed() {
        let document = GhosttyConfigDocument(text: "theme = light:Nope,dark:Catppuccin Mocha\nfont-family = Gone\na = 1\na = 2\nkeybind = cmd+d=x\nkeybind = super+d=y")
        let kinds = GhosttyAdvisor.findings(in: document, context: context).map(\.kind)
        for kind in [GhosttyFinding.Kind.missingTheme("Nope"), .missingFont("Gone"), .repeated(key: "a"), .repeatedShortcut("⌘D")] { #expect(kinds.contains(kind)) }
    }

    @Test func suggestionsStopOnceTaken() {
        let options: Set<String> = ["notify-on-command-finish", "shell-integration-features"]
        var document = GhosttyConfigDocument(text: "font-size = 12\n")
        let suggestions = GhosttyAdvisor.findings(in: document, context: .init(options: options))
        #expect(suggestions.map(\.kind) == [.quickTerminal, .commandNotifications, .remoteTerminfo])
        for item in suggestions { GhosttyAdvisor.fix(item, in: &document, options: options) }
        #expect(GhosttyAdvisor.findings(in: document, context: .init(options: options)).isEmpty)
    }

    @Test func anOlderGhosttyKeepsTheOldNames() {
        #expect(GhosttyKeyNames.supported("scrollback-limit-bytes", by: ["scrollback-limit"]) == "scrollback-limit")
        #expect(GhosttyKeyNames.supported("scrollback-limit-bytes", by: ["scrollback-limit-bytes"]) == "scrollback-limit-bytes")
        #expect(GhosttyAdvisor.findings(in: .init(text: "scrollback-limit = 90000000"), context: .init(options: ["scrollback-limit"])).filter { !$0.isSuggestion }.isEmpty)
    }
}

@Suite struct GhosttyReferenceTests {
    @Test func optionsShareTheCommentAboveThem() {
        let options = GhosttyOption.parse("# The font.\n# \n# More.\nfont-family = \nfont-family-bold = \n\n# Size.\nfont-size = 13\nkeybind = a=b\nkeybind = c=d\n")
        #expect(options.map(\.name) == ["font-family", "font-family-bold", "font-size", "keybind"])
        #expect(options[1].documentation == "The font.\n\nMore.")
        #expect(options[2].defaults == ["13"])
        #expect(options[3].defaults == ["a=b", "c=d"])
    }

    @Test func actionsKeepTheirParagraphs() {
        let actions = GhosttyAction.parse("ignore:\n  Ignore this.\n  \n  Really.\n\nunbind:\n  Unbind:\n")
        #expect(actions == [GhosttyAction(name: "ignore", documentation: "Ignore this.\n\nReally."), GhosttyAction(name: "unbind", documentation: "Unbind:")])
    }

    @Test func diagnosticsNameTheirLine() {
        let output = "/private/tmp/x/config:4:font-size: invalid value \"abc\"\ntheme \"nope\" not found\n"
        #expect(GhosttyDiagnostic.parse(output, path: "/tmp/x/config") == [GhosttyDiagnostic(line: 4, message: "font-size: invalid value \"abc\""),
                                                                          GhosttyDiagnostic(line: nil, message: "theme \"nope\" not found")])
    }

    @Test func themesAndPairsAreRead() {
        let theme = GhosttyTheme(name: "T", isCustom: false, config: .init(text: "background = #1e1e2e\nforeground = cdd6f4\npalette = 1=#f38ba8\n"))
        #expect(theme.isDark)
        #expect(theme.palette[1].text == "#f38ba8")
        #expect(theme.overridden(by: .init(text: "background = #fff")).isDark == false)
        let pair = GhosttyThemeChoice("dark:A,light:B")
        #expect(pair == GhosttyThemeChoice(light: "B", dark: "A"))
        #expect(pair.value == "light:B,dark:A")
        #expect(GhosttyThemeChoice("Dracula").value == "Dracula")
        #expect(GhosttyThemeChoice(nil).value == nil)
    }

    @Test func numbersAreWrittenAsPeopleTypeThem() {
        let points = GhosttySetting.Scale(range: 8...32, step: 0.5, decimals: 1), percent = GhosttySetting.Scale(range: 0...60, step: 1, suffix: "%")
        #expect(points.text(13) == "13")
        #expect(points.text(13.5) == "13.5")
        #expect(percent.text(20) == "20%")
        #expect(percent.number("10%") == 10)
    }

    @Test func onlyAGhosttyKnownToReloadGetsTheSignal() {
        let old = Date(timeIntervalSince1970: 1), new = Date(timeIntervalSince1970: 2), version = GhosttyVersion("1.4.0")
        #expect(LiveGhosttyController.canSignal(version: version, launched: new, installed: old, sameApp: true))
        #expect(!LiveGhosttyController.canSignal(version: version, launched: old, installed: new, sameApp: true), "updated while running")
        #expect(!LiveGhosttyController.canSignal(version: GhosttyVersion("1.3.1"), launched: new, installed: old, sameApp: true))
        #expect(!LiveGhosttyController.canSignal(version: version, launched: new, installed: old, sameApp: false))
        #expect(!LiveGhosttyController.canSignal(version: version, launched: nil, installed: old, sameApp: true))
        #expect(GhosttyVersion("1.10") > GhosttyVersion("1.9.2"))
        #expect(GhosttyVersion("1.4") == GhosttyVersion("1.4.0"))
    }
}
