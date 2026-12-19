import XCTest
@testable import MacPocketCore
@testable import MacPocketWindowSwitcher
import MacPocketTestSupport

final class SwitcherNavigationTests: XCTestCase {
    private func resolve(_ code: UInt16, _ text: String = "", options: SwitcherNavigationOptions = .init(arrows: true,vim: true),
                         modifiers: SwitcherModifiers = .option, held: SwitcherModifiers = .option, shift: Bool = false,
                         searching: Bool = false, bindings: [SwitcherActionBinding] = SwitcherActionBinding.defaults) -> SwitcherPanelKeyCommand? {
        SwitcherPanelInput.command(keyCode: code,characters: text,modifiers: modifiers,shift: shift,held: held,
                                  isSearching: searching,options: options,bindings: bindings)
    }
    func testLegacyDefaultsRetainArrowsAndDoNotEnableVimOrWritePreferences() {
        let defaults = temporaryDefaults()
        XCTAssertEqual(SwitcherNavigationOptions.load(defaults),.init(arrows: true,vim: false))
        XCTAssertNil(defaults.object(forKey: SwitcherNavigationOptions.arrowsKey))
        XCTAssertNil(defaults.object(forKey: SwitcherNavigationOptions.vimKey))
        defaults.set(false,forKey: SwitcherNavigationOptions.arrowsKey)
        defaults.set(true,forKey: SwitcherNavigationOptions.vimKey)
        XCTAssertEqual(SwitcherNavigationOptions.load(defaults),.init(arrows: false,vim: true))
        defaults.set("invalid",forKey: SwitcherNavigationOptions.arrowsKey)
        defaults.set([],forKey: SwitcherNavigationOptions.vimKey)
        XCTAssertEqual(SwitcherNavigationOptions.load(defaults),.init())
    }
    func testArrowAndVimOptionsAreIndependent() {
        XCTAssertEqual(resolve(124,options: .init(arrows: true,vim: false)),.move(backwards: false,count: 1))
        XCTAssertNil(resolve(4,"h",options: .init(arrows: true,vim: false)))
        XCTAssertEqual(resolve(124,options: .init(arrows: false,vim: true)),.ignore)
        XCTAssertEqual(resolve(4,"h",options: .init(arrows: false,vim: true)),.move(backwards: true,count: 1))
    }
    func testDirectionsDistinguishRowsFromLinearCycling() {
        XCTAssertEqual(resolve(4,"h"),.move(backwards: true,count: 1))
        XCTAssertEqual(resolve(37,"l"),.move(backwards: false,count: 1))
        XCTAssertEqual(resolve(123),.move(backwards: true,count: 1))
        XCTAssertEqual(resolve(124),.move(backwards: false,count: 1))
        XCTAssertEqual(resolve(38,"j"),.row(backwards: false))
        XCTAssertEqual(resolve(40,"k"),.row(backwards: true))
        XCTAssertEqual(resolve(125),.row(backwards: false))
        XCTAssertEqual(resolve(126),.row(backwards: true))
    }
    func testVimUsesLogicalCharactersRatherThanUSPhysicalPositions() {
        XCTAssertEqual(resolve(6,"h"),.move(backwards: true,count: 1))
        XCTAssertNil(resolve(4,"x"))
        XCTAssertNil(resolve(4,"H"))
        XCTAssertNil(resolve(6,"ş"))
        XCTAssertNil(resolve(6,"hj"))
    }
    func testSearchLeavesVimLettersSlashAndShiftedLettersAsText() {
        for (code,text) in [(UInt16(4),"h"),(38,"j"),(40,"k"),(37,"l"),(44,"/")] {
            XCTAssertNil(resolve(code,text,searching: true))
        }
        XCTAssertNil(resolve(4,"H",shift: true))
        XCTAssertEqual(resolve(44,"/"),.action(.search))
        XCTAssertEqual(resolve(26,"/",shift: true),.action(.search))
        XCTAssertEqual(resolve(26,"/",shift: true,bindings: [.init(action: .close,keyCode: 26,shift: true)]),.action(.close))
        XCTAssertNil(resolve(44,"/",options: .init()))
    }
    func testOpeningModifiersAreConsumedButExtraModifiersDoNotNavigate() {
        XCTAssertEqual(resolve(4,"h",modifiers: [.control,.option],held: [.control,.option]),.move(backwards: true,count: 1))
        XCTAssertNil(resolve(4,"h",modifiers: [.control,.option]))
        XCTAssertEqual(resolve(124,modifiers: [.control,.option]),.ignore)
        XCTAssertEqual(resolve(48,modifiers: [.control,.option]),.ignore)
        XCTAssertEqual(resolve(125,shift: true),.row(backwards: false))
    }
    func testTabShiftTabAndEscapeStayReachableWithBothNavigationOptionsOff() {
        let off = SwitcherNavigationOptions(arrows: false,vim: false)
        XCTAssertEqual(resolve(48,options: off,bindings: []),.move(backwards: false,count: 1))
        XCTAssertEqual(resolve(48,options: off,shift: true,bindings: []),.move(backwards: true,count: 1))
        XCTAssertEqual(resolve(53,options: off,bindings: []),.action(.cancel))
    }
    func testExplicitBareLetterActionPrecedesVimButNeverConsumesSearchText() {
        let bindings = [SwitcherActionBinding(action: .hide,keyCode: 4)]
        XCTAssertTrue(SwitcherActionBindings.problems(bindings).isEmpty)
        XCTAssertEqual(resolve(4,"h",bindings: bindings),.action(.hide))
        XCTAssertNil(resolve(4,"h",searching: true,bindings: bindings))
        XCTAssertEqual(resolve(44,"/",bindings: [.init(action: .close,keyCode: 44)]),.action(.close))
    }
    func testCustomArrowActionCanReplaceNavigationEvenWhenArrowsAreOff() {
        let bindings = [SwitcherActionBinding(action: .choose,keyCode: 124)]
        XCTAssertTrue(SwitcherActionBindings.problems(bindings).isEmpty)
        XCTAssertEqual(resolve(124,options: .init(arrows: false),bindings: bindings),.action(.choose))
        XCTAssertEqual(resolve(124,searching: true,bindings: bindings),.action(.choose))
        XCTAssertFalse(SwitcherActionBindings.problems([.init(action: .close,keyCode: 48)]).isEmpty)
    }
    func testKeypadEnterAliasOnlyExistsForTheUnmodifiedReturnChoiceBinding() {
        XCTAssertEqual(resolve(76),.action(.choose))
        XCTAssertNil(resolve(76,bindings: [.init(action: .choose,keyCode: nil)]))
        XCTAssertNil(resolve(76,bindings: [.init(action: .choose,keyCode: 36,modifiers: .control)]))
        XCTAssertNil(resolve(76,shift: true))
    }
    func testConflictWarningsFollowTheCurrentLayoutAndDoNotChangeBindings() {
        let bindings: [SwitcherActionBinding] = [.init(action: .close,keyCode: 6),.init(action: .hide,keyCode: 4),
            .init(action: .previous,keyCode: 123,shift: true),.init(action: .quit,keyCode: 37,modifiers: .command)]
        let options = SwitcherNavigationOptions(arrows: true,vim: true)
        XCTAssertEqual(options.overriddenBindings(bindings,characters: [6:"h",4:"d",37:"l"]).map(\.action),[.close,.previous])
        XCTAssertTrue(SwitcherNavigationOptions(arrows: false,vim: false).overriddenBindings(bindings,characters: [6:"h"]).isEmpty)
        XCTAssertEqual(options.overriddenBindings([.init(action: .search,keyCode: 26,shift: true)],characters: [26:"7"],shiftedCharacters: [26:"/"]).map(\.action),[.search])
        XCTAssertEqual(bindings[0].keyCode,6)
    }
    func testIncompleteRowsClampColumnsAndWrapRowsInsteadOfFlatWindowCount() {
        let down = (0..<5).map { WindowSwitchSelection.rowDestination(index: $0,windowCount: 5,columns: 3,backwards: false) }
        let up = (0..<5).map { WindowSwitchSelection.rowDestination(index: $0,windowCount: 5,columns: 3,backwards: true) }
        XCTAssertEqual(down,[3,4,4,0,1])
        XCTAssertEqual(up,[3,4,4,0,1])
        XCTAssertEqual(WindowSwitchSelection.rowDestination(index: 7,windowCount: 8,columns: 3,backwards: false),1)
        XCTAssertEqual(WindowSwitchSelection.rowDestination(index: 4,windowCount: 8,columns: 3,backwards: true),1)
    }
    func testRowGeometryHandlesEmptySingleColumnSingleRowAndExtremeInputs() {
        XCTAssertNil(WindowSwitchSelection.rowDestination(index: 0,windowCount: 0,columns: 3,backwards: false))
        XCTAssertEqual(WindowSwitchSelection.rowDestination(index: 2,windowCount: 5,columns: 1,backwards: false),3)
        XCTAssertEqual(WindowSwitchSelection.rowDestination(index: 0,windowCount: 5,columns: 0,backwards: true),4)
        XCTAssertEqual(WindowSwitchSelection.rowDestination(index: 2,windowCount: 5,columns: .max,backwards: false),2)
        XCTAssertEqual(WindowSwitchSelection.rowDestination(index: .max - 1,windowCount: .max,columns: .max,backwards: false),.max - 1)
    }
    func testQueuedMixedDirectionsReplayAgainstTheFreshListWithoutLosingOrder() {
        let windows = (0..<5).map { index in SwitchableWindow(id: "w\(index)",processID: 1,application: "Fixture",title: "",applicationURL: nil,
            minimized: false,hidden: false,fullScreen: false,frontmost: false,windowAccessible: false,canClose: false,canMinimize: false,
            canFullScreen: false,launchedAt: nil,lastFocusedAt: nil,windowID: UInt32(index+1)) }
        XCTAssertEqual(WindowSwitchSelection.applying([.row(backwards: false),.linear(-1)],to: windows,preserving: "w2",columns: 3),"w3")
        XCTAssertEqual(WindowSwitchSelection.applying([.linear(-1),.row(backwards: false)],to: windows,preserving: "w2",columns: 3),"w4")
        XCTAssertEqual(WindowSwitchSelection.applying([.linear(.min)],to: windows,preserving: "w0",columns: 3),"w2")
        XCTAssertNil(WindowSwitchSelection.applying([.row(backwards: false)],to: [],preserving: nil,columns: 3))
    }

    func testNumberKeysPickTheCardAtTheirPositionFromTheNumberRowAndTheKeypad() {
        let row: [UInt16] = [18,19,20,21,23,22,26,28,25], keypad: [UInt16] = [83,84,85,86,87,88,89,91,92]
        for position in 0..<9 {
            XCTAssertEqual(resolve(row[position],"\(position + 1)"),.pick(position: position))
            XCTAssertEqual(resolve(keypad[position],"\(position + 1)"),.pick(position: position))
        }
        XCTAssertNil(resolve(29,"0"),"zero is not a position")
        XCTAssertEqual(resolve(18,"&"),.pick(position: 0),"the key, not its character, so AZERTY's number row works")
        XCTAssertEqual(resolve(18,"1",modifiers: [],held: []),.pick(position: 0),"a panel kept open without held modifiers")
    }
    func testNumberKeysStayTextWhileSearchingAndNeverTakeShiftOrExtraModifiers() {
        XCTAssertNil(resolve(18,"1",searching: true),"searching, even with nothing typed yet, types the digit")
        XCTAssertNil(resolve(18,"!",shift: true))
        XCTAssertNil(resolve(18,"1",modifiers: [.option,.control]))
        XCTAssertNil(resolve(18,"1",options: .init(numbers: false)))
    }
    func testACustomNumberKeyActionComesBeforeChoosingByPosition() {
        let bindings = [SwitcherActionBinding(action: .close,keyCode: 19)]
        XCTAssertTrue(SwitcherActionBindings.problems(bindings).isEmpty)
        XCTAssertEqual(resolve(19,"2",bindings: bindings),.action(.close))
        XCTAssertEqual(resolve(18,"1",bindings: bindings),.pick(position: 0))
        XCTAssertEqual(SwitcherNavigationOptions(arrows: false).overriddenBindings(bindings,characters: [19:"2"]).map(\.action),[.close])
        XCTAssertTrue(SwitcherNavigationOptions(arrows: false,numbers: false).overriddenBindings(bindings,characters: [19:"2"]).isEmpty)
        XCTAssertTrue(SwitcherNavigationOptions(arrows: false).overriddenBindings([.init(action: .close,keyCode: 19,shift: true)],characters: [:]).isEmpty)
    }
    func testNumberHintsAppearOnlyOnTheFirstNineCardsWhenTheKeysWouldChooseThem() {
        let options = SwitcherNavigationOptions()
        XCTAssertEqual((0..<12).map { options.numberHint(at: $0,count: 12,isSearching: false) },[1,2,3,4,5,6,7,8,9,nil,nil,nil])
        XCTAssertEqual((0..<3).map { options.numberHint(at: $0,count: 3,isSearching: false) },[1,2,3])
        XCTAssertNil(options.numberHint(at: 0,count: 1,isSearching: false),"a single card needs no number")
        XCTAssertNil(options.numberHint(at: 0,count: 5,isSearching: true))
        XCTAssertNil(options.numberHint(at: -1,count: 5,isSearching: false))
        XCTAssertNil(SwitcherNavigationOptions(numbers: false).numberHint(at: 0,count: 5,isSearching: false))
    }
    func testNumberShortcutsHeldWithAnotherListsModifiersAreReportedButStayValid() {
        let optionTab = SwitcherShortcut.defaultOptionTab
        let optionOne = SwitcherShortcut(keyCode: 18,modifiers: .option)
        let commandTwo = SwitcherShortcut(keyCode: 19,modifiers: .command)
        let controlOptionThree = SwitcherShortcut(keyCode: 20,modifiers: [.control,.option],holdModifiers: .control)
        let controlFour = SwitcherShortcut(keyCode: 21,modifiers: .control)
        let list = [optionTab,optionOne,commandTwo,controlOptionThree,controlFour]
        XCTAssertTrue(SwitcherShortcutValidation.problems(list).isEmpty,"a warning, not a reason to stop registering")
        XCTAssertEqual(SwitcherNavigationOptions().shadowedShortcuts(list).map(\.id),[optionOne.id,commandTwo.id,controlFour.id])
        XCTAssertTrue(SwitcherNavigationOptions(numbers: false).shadowedShortcuts(list).isEmpty)
        XCTAssertTrue(SwitcherNavigationOptions().shadowedShortcuts([optionTab]).isEmpty)
    }
    func testAQueuedPositionReplaysOnTheFreshListAndIgnoresPositionsPastItsEnd() {
        let windows = (0..<4).map { index in SwitchableWindow(id: "w\(index)",processID: 1,application: "Fixture",title: "",applicationURL: nil,
            minimized: false,hidden: false,fullScreen: false,frontmost: false,windowAccessible: false,canClose: false,canMinimize: false,
            canFullScreen: false,launchedAt: nil,lastFocusedAt: nil,windowID: UInt32(index+1)) }
        XCTAssertEqual(WindowSwitchSelection.applying([.linear(1),.position(3)],to: windows,preserving: "w0",columns: 2),"w3")
        XCTAssertEqual(WindowSwitchSelection.applying([.position(2),.linear(1)],to: windows,preserving: "w0",columns: 2),"w3")
        XCTAssertEqual(WindowSwitchSelection.applying([.position(7)],to: windows,preserving: "w1",columns: 2),"w1")
        XCTAssertEqual(SwitcherKeys.digitPosition(for: 25),8)
        XCTAssertNil(SwitcherKeys.digitPosition(for: 82),"keypad 0")
    }
    func testTheKeyAboveTabNarrowsTheListOutsideSearchAndShiftStepsTheLocation() {
        XCTAssertEqual(resolve(50,"`"),.toggleApplicationScope)
        XCTAssertEqual(resolve(50,"\"",modifiers: [],held: []),.toggleApplicationScope,"by key code, whatever the layout types")
        XCTAssertEqual(resolve(50,"~",shift: true),.cycleLocationScope)
        XCTAssertEqual(resolve(50,"`",options: .init(arrows: false,vim: false,numbers: false)),.toggleApplicationScope)
        XCTAssertNil(resolve(50,"`",searching: true),"searching types it")
        XCTAssertNil(resolve(50,"`",modifiers: [.option,.command]),"⌘` stays the system's")
        let custom = [SwitcherActionBinding(action: .hide,keyCode: 50)]
        XCTAssertEqual(resolve(50,"`",bindings: custom),.action(.hide))
        XCTAssertEqual(SwitcherNavigationOptions(arrows: false).overriddenBindings(custom,characters: [:]).map(\.action),[.hide])
    }
}
