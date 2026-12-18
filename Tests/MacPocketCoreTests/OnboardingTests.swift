import CoreGraphics
import XCTest
@testable import MacPocketCore
import MacPocketTestSupport

final class OnboardingTests: XCTestCase {
    private func defaults() -> UserDefaults {
        temporaryDefaults()
    }

    func testStepsMoveForwardAndBack() {
        XCTAssertEqual(OnboardingStep.allCases, [.welcome, .choices, .permissions, .preferences, .finish])
        XCTAssertTrue(OnboardingStep.welcome.isFirst)
        XCTAssertEqual(OnboardingStep.welcome.next, .choices)
        XCTAssertEqual(OnboardingStep.choices.next, .permissions)
        XCTAssertEqual(OnboardingStep.permissions.previous, .choices)
        XCTAssertEqual(OnboardingStep.finish.previous, .preferences)
        XCTAssertTrue(OnboardingStep.finish.isLast)
        XCTAssertNil(OnboardingStep.finish.next)
        XCTAssertEqual(OnboardingStep.allCases.map(\.position), [0, 1, 2, 3, 4])
    }

    /// A run interrupted before the choices page existed stored these numbers; they must resume the same pages.
    func testStoredStepsFromEarlierVersionsResumeTheSamePage() {
        XCTAssertEqual(OnboardingStep.allCases.map(\.rawValue), [0, 4, 1, 2, 3])
        let store = defaults()
        store.set(1, forKey: "MacPocket.onboarding.resumeStep")
        XCTAssertEqual(OnboardingRecord.resumeStep(store), .permissions)
        store.set(2, forKey: "MacPocket.onboarding.resumeStep")
        XCTAssertEqual(OnboardingRecord.resumeStep(store), .preferences)
        OnboardingRecord.saveResumeStep(.choices, store)
        XCTAssertEqual(OnboardingRecord.resumeStep(store), .choices)
    }

    /// Continuing without touching anything keeps every module and switch as it is, also for a wizard reopened from
    /// Settings with a hand-picked module set.
    func testUntouchedChoicesKeepTheCurrentState() {
        let custom = PocketModulePreset.essentials.modules.subtracting([.textSnippets]).union([.screenshot, .ssh])
        let choices = OnboardingChoices(modules: custom, switchedOn: [.clipboardHistory, .textSnippets])
        XCTAssertNil(choices.preset, "a hand-picked set matches no preset")
        XCTAssertEqual(choices.modules(current: custom), custom)
        XCTAssertEqual(choices.features, [.clipboardHistory, .screenshot],
                       "text snippets' module is off, so its switch does not count")
        let everything = OnboardingChoices(modules: Set(PocketModule.allCases), switchedOn: [])
        XCTAssertEqual(everything.preset, .everything)
        XCTAssertEqual(everything.modules(current: Set(PocketModule.allCases)), Set(PocketModule.allCases))
    }

    /// A lighter preset drops the features it has no module for; turning one back on brings its module along.
    func testPresetAndFeatureTogetherDecideTheModules() {
        var choices = OnboardingChoices(modules: Set(PocketModule.allCases), switchedOn: [.clipboardHistory])
        choices.select(.essentials)
        XCTAssertFalse(PocketModulePreset.essentials.modules.contains(.screenshot))
        XCTAssertEqual(choices.features, [.clipboardHistory])
        XCTAssertEqual(choices.modules(current: Set(PocketModule.allCases)), PocketModulePreset.essentials.modules)
        choices.features.insert(.screenshot)
        XCTAssertEqual(choices.modules(current: []), PocketModulePreset.essentials.modules.union([.screenshot]))
        choices.select(.everything)
        choices.features.remove(.screenshot)
        XCTAssertFalse(choices.modules(current: []).contains(.screenshot), "Screenshot off turns its module off")
    }

    /// Continue without an edit changes nothing.
    func testContinueWithoutAnEditChangesNothing() {
        let all = Set(PocketModule.allCases)
        let start = OnboardingChoices(modules: all, switchedOn: [.mouseScrolling])
        XCTAssertEqual(start.change(from: start, current: all), OnboardingChange(modules: all, switchOn: [], switchOff: []))
    }

    /// A lighter preset turns modules off but leaves their tools' own settings as they were, like Settings › Modules.
    func testALighterPresetKeepsTheSettingsOfTheModulesItTurnsOff() {
        let all = Set(PocketModule.allCases)
        let start = OnboardingChoices(modules: all, switchedOn: [.mouseScrolling])
        var choices = start
        choices.select(.essentials)
        XCTAssertFalse(PocketModulePreset.essentials.modules.contains(.mouseScroll))
        let change = choices.change(from: start, current: all)
        XCTAssertEqual(change.modules, PocketModulePreset.essentials.modules)
        XCTAssertEqual(change.switchOff, [], "mouse scrolling's own setting was turned off")
        XCTAssertEqual(change.switchOn, [])
    }

    /// A toggle flips exactly its own switch.
    func testATogglesFlipsOnlyItsOwnSwitch() {
        let all = Set(PocketModule.allCases)
        let start = OnboardingChoices(modules: all, switchedOn: [.windowSnapping])
        var choices = start
        choices.features.insert(.clipboardHistory)
        choices.features.remove(.windowSnapping)
        let change = choices.change(from: start, current: all)
        XCTAssertEqual(change.switchOn, [.clipboardHistory])
        XCTAssertEqual(change.switchOff, [.windowSnapping])
        XCTAssertEqual(change.modules, all)
    }

    /// The permissions page asks only for what the chosen modules use.
    func testPermissionsFollowTheChosenModules() {
        var choices = OnboardingChoices(modules: Set(PocketModule.allCases), switchedOn: [])
        XCTAssertEqual(choices.permissions(current: Set(PocketModule.allCases)), OnboardingPermission.allCases)
        choices.select(.essentials)
        let essentials = choices.permissions(current: [])
        XCTAssertLessThan(essentials.count, OnboardingPermission.allCases.count)
        XCTAssertEqual(essentials, OnboardingPermission.allCases.filter {
            PermissionUsageMap.usage($0, availableModules: PocketModulePreset.essentials.modules).isRelevant
        })
    }

    func testRecordPresentsOnceAndResumesAnInterruptedRun() {
        let store = defaults()
        XCTAssertTrue(OnboardingRecord.needsPresentation(store))
        XCTAssertFalse(OnboardingRecord.wasEverCompleted(store), "a fresh install")
        XCTAssertEqual(OnboardingRecord.resumeStep(store), .welcome)
        OnboardingRecord.saveResumeStep(.permissions, store)
        XCTAssertEqual(OnboardingRecord.resumeStep(store), .permissions, "A relaunch for a permission comes back to the list")
        OnboardingRecord.markCompleted(store)
        XCTAssertFalse(OnboardingRecord.needsPresentation(store))
        XCTAssertTrue(OnboardingRecord.wasEverCompleted(store))
        XCTAssertEqual(OnboardingRecord.resumeStep(store), .welcome)
    }

    func testEveryPermissionOpensItsOwnPane() {
        let urls = OnboardingPermission.allCases.map { $0.settingsURL(bundleIdentifier: "com.example.app").absoluteString }
        XCTAssertEqual(Set(urls).count, urls.count)
        XCTAssertTrue(urls.allSatisfy { $0.hasPrefix("x-apple.systempreferences:") })
        XCTAssertEqual(OnboardingPermission.fullDiskAccess.settingsURL().absoluteString,
                       "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
        XCTAssertTrue(OnboardingPermission.notifications.settingsURL(bundleIdentifier: "com.example.app").absoluteString.hasSuffix("?id=com.example.app"))
        XCTAssertEqual(OnboardingPermission.allCases.filter(\.acceptsDraggedApp),
                       [.accessibility, .screenRecording, .fullDiskAccess, .inputMonitoring])
        XCTAssertTrue(OnboardingPermission.allCases.allSatisfy { $0.acceptsDraggedApp != $0.hasSystemPrompt })
    }

    func testFullDiskAccessProbeNeedsAReadableFile() throws {
        let readable = FileManager.default.temporaryDirectory.appendingPathComponent("probe-\(UUID().uuidString)")
        try Data("x".utf8).write(to: readable)
        defer { try? FileManager.default.removeItem(at: readable) }
        XCTAssertFalse(FullDiskAccessProbe.granted(checking: ["/nonexistent/\(UUID().uuidString)"]), "Missing files prove nothing")
        XCTAssertTrue(FullDiskAccessProbe.granted(checking: ["/nonexistent/x", readable.path]))
    }

    func testHelperSitsBesideTheSettingsWindowAndStaysOnScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let panel = CGSize(width: 300, height: 120)
        let centred = CGRect(x: 600, y: 300, width: 700, height: 600)
        XCTAssertEqual(PermissionHelperPlacement.frame(panel: panel, beside: centred, within: screen),
                       CGRect(x: 1312, y: 780, width: 300, height: 120), "Right of the window, top aligned")

        let rightEdge = CGRect(x: 1200, y: 300, width: 700, height: 600)
        let below = PermissionHelperPlacement.frame(panel: panel, beside: rightEdge, within: screen)
        XCTAssertEqual(below.maxY, rightEdge.minY - 12)

        let full = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let inside = PermissionHelperPlacement.frame(panel: panel, beside: full, within: screen)
        XCTAssertTrue(screen.contains(inside))

        XCTAssertEqual(PermissionHelperPlacement.appKitRect(fromWindowList: CGRect(x: 10, y: 100, width: 200, height: 300), primaryScreenHeight: 1080),
                       CGRect(x: 10, y: 680, width: 200, height: 300))
    }
}
