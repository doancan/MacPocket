import XCTest
@testable import MacPocketApp
import MacPocketCore
import MacPocketTestSupport

@MainActor private final class QuietDriver: MultitouchDeviceDriving {
    var isAvailable = true
    func deviceKeys() -> Set<UInt64> { [1] }
    func startDevices() -> Set<UInt64> { [1] }
    func stopDevices() {}
    func observeHardware(willSleep: @escaping @MainActor () -> Void, changed: @escaping @MainActor (Bool) -> Void) {}
    func stopObservingHardware() {}
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func increment() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}

private final class StandInTap: TrackpadEventTapping {
    private(set) var stopped = 0
    func stop() { stopped += 1 }
}

/// Pause, haptics and whole-settings changes on a service that is started but never reaches the system: stand-in
/// taps, a quiet driver and a clock the test moves.
@MainActor
final class TrackpadPauseServiceTests: XCTestCase {
    private var now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private var feedback = 0
    private var clickTaps: [StandInTap] = []
    private var motionTaps: [StandInTap] = []

    private func makeService(_ defaults: UserDefaults, recorder: RecordingInputActions? = nil) -> (TrackpadGestureService, TrackpadContactStream) {
        let stream = TrackpadContactStream(driver: QuietDriver(), hub: TrackpadContactHub())
        let service = TrackpadGestureService(
            defaults: defaults, stream: stream, executor: recorder ?? RecordingInputActions(defaults: defaults), usesHardware: false,
            secondsSinceLeftClick: { .infinity }, frontmostApplication: { "com.example.browser" }, systemPreferences: { [] },
            secureInput: { false },
            startClickTap: { [unowned self] _ in let tap = StandInTap(); clickTaps.append(tap); return tap },
            startMotionTap: { [unowned self] _ in let tap = StandInTap(); motionTaps.append(tap); return tap },
            now: { [unowned self] in now }, gestureFeedback: { [unowned self] in feedback += 1 })
        return (service, stream)
    }

    /// Every kind of listener: the arbiter, the click tap and the motion tap.
    private func assignEverything(_ service: TrackpadGestureService) {
        var settings = service.settings
        settings.applyRecommended(systemSpacesSwipe: false)
        settings.set(.init(.middleClick), for: .threeFingerClick, application: nil)
        settings.blockSystemZoom = true
        service.settings = settings
    }

    func testAPauseUnsubscribesEverythingAndResumeRestoresIt() {
        let defaults = temporaryDefaults()
        let recorder = RecordingInputActions(defaults: defaults)
        let (service, stream) = makeService(defaults, recorder: recorder)
        service.start()
        assignEverything(service)
        XCTAssertTrue(service.listening)
        XCTAssertNotNil(service.activeConfiguration)
        XCTAssertEqual(service.moduleDiagnosticResources["clickTap"], 1)
        XCTAssertEqual(service.moduleDiagnosticResources["motionTap"], 1)

        service.pause(for: .fifteenMinutes)
        XCTAssertEqual(service.pause, .until(now.addingTimeInterval(900)))
        XCTAssertFalse(service.listening)
        XCTAssertEqual(stream.subscriberCount, 0, "fully unsubscribed")
        XCTAssertNil(service.activeConfiguration)
        XCTAssertEqual(clickTaps.map(\.stopped), [1])
        XCTAssertEqual(motionTaps.map(\.stopped), [1])
        XCTAssertEqual(service.moduleDiagnosticResources["permissionTimer"], 0)
        XCTAssertEqual(service.moduleDiagnosticResources["frontmostObserver"], 0)
        service.handle(.tap(.threeFingerTap, half: .left))
        service.handle(.rotation(clockwise: true, steps: 1))
        XCTAssertTrue(recorder.performed.isEmpty, "a gesture delivered while paused does nothing")
        XCTAssertTrue(service.settings.enabled, "pausing never touches the settings")

        service.resume()
        XCTAssertNil(service.pause)
        XCTAssertTrue(service.listening)
        XCTAssertEqual(stream.subscriberCount, 1)
        XCTAssertEqual(service.moduleDiagnosticResources["clickTap"], 1)
        XCTAssertEqual(service.moduleDiagnosticResources["motionTap"], 1)
        service.handle(.rotation(clockwise: true, steps: 1))
        XCTAssertEqual(recorder.performed.map(\.action), [.nextTab])
        service.stopForModule()
        XCTAssertTrue(service.moduleDiagnosticResources.values.allSatisfy { $0 == 0 })
    }

    func testATimedPauseEndsWithOneTimerAndSurvivesARelaunch() {
        let defaults = temporaryDefaults()
        let (service, _) = makeService(defaults)
        service.start()
        assignEverything(service)
        service.pause(for: .oneHour)
        let end = now.addingTimeInterval(3_600)
        XCTAssertEqual(service.pauseTimerFireDate, end, "one timer at the end, no polling")
        XCTAssertEqual(service.moduleDiagnosticResources["pauseTimer"], 1)
        XCTAssertEqual(service.moduleDiagnosticResources["wakeObserver"], 1)

        let (relaunched, _) = makeService(defaults)
        XCTAssertEqual(relaunched.pause, .until(end), "the end is stored")
        relaunched.start()
        XCTAssertFalse(relaunched.listening)
        XCTAssertEqual(relaunched.pauseTimerFireDate, end)
        relaunched.stopForModule()
        XCTAssertNil(relaunched.pauseTimerFireDate, "no timer while the module is off")

        now = end.addingTimeInterval(-1)
        service.diagnosticPauseTimerFired()
        XCTAssertNotNil(service.pause, "an early wake changes nothing")
        XCTAssertEqual(service.pauseTimerFireDate, end, "and the pause keeps a timer, as after the clock went back")
        now = end
        service.diagnosticPauseTimerFired()
        XCTAssertNil(service.pause)
        XCTAssertTrue(service.listening)
        XCTAssertNil(service.pauseTimerFireDate)
        XCTAssertNil(TrackpadGesturePause.load(from: defaults, now: now))
        service.stopForModule()
    }

    func testAPauseThatEndedWhileQuitOrAsleepIsGoneOnStart() {
        let defaults = temporaryDefaults()
        TrackpadGesturePause.save(.starting(.fifteenMinutes, at: now), to: defaults)
        now = now.addingTimeInterval(901)
        let (service, _) = makeService(defaults)
        XCTAssertNil(service.pause)
        TrackpadGesturePause.save(.starting(.fifteenMinutes, at: now), to: defaults)
        let (running, _) = makeService(defaults)
        running.start()
        assignEverything(running)
        XCTAssertNotNil(running.pause)
        now = now.addingTimeInterval(901)
        running.refreshEnvironment()
        XCTAssertNil(running.pause, "noticed when MacPocket becomes active or wakes, whatever the timer did")
        XCTAssertTrue(running.listening)
        running.stopForModule()
    }

    func testPausingUntilResumedHasNoTimer() {
        let defaults = temporaryDefaults()
        let (service, _) = makeService(defaults)
        service.start()
        assignEverything(service)
        service.pause(for: .untilResumed)
        XCTAssertEqual(service.pause, .untilResumed)
        XCTAssertNil(service.pauseTimerFireDate)
        XCTAssertEqual(service.moduleDiagnosticResources["wakeObserver"], 0)
        now = now.addingTimeInterval(86_400 * 30)
        service.refreshEnvironment()
        XCTAssertEqual(service.pause, .untilResumed)
        XCTAssertFalse(service.listening)
        service.stopForModule()
    }

    func testTheIntentPausesAndResumesEvenWithTheModuleOff() {
        let defaults = temporaryDefaults()
        let (service, _) = makeService(defaults)
        XCTAssertTrue(TrackpadPauseIntentRunner.run(.oneHour, service: service))
        XCTAssertEqual(TrackpadGesturePause.load(from: defaults, now: now), .until(now.addingTimeInterval(3_600)))
        XCTAssertTrue(TrackpadPauseIntentRunner.run(.untilResumed, service: service))
        XCTAssertEqual(service.pause, .untilResumed)
        XCTAssertFalse(TrackpadPauseIntentRunner.run(.resume, service: service))
        XCTAssertNil(TrackpadGesturePause.load(from: defaults, now: now))
        XCTAssertFalse(TrackpadPauseIntentRunner.run(.resume, service: service), "resuming twice is harmless")
        for value in TrackpadPauseIntentValue.allCases {
            XCTAssertNotNil(TrackpadPauseIntentValue.caseDisplayRepresentations[value])
            XCTAssertFalse(TrackpadPauseIntentRunner.summary(value).isEmpty)
        }
    }

    func testHapticFeedbackOnlyWhenAskedForAndAnActionRan() {
        let defaults = temporaryDefaults()
        let recorder = RecordingInputActions(defaults: defaults)
        let (service, _) = makeService(defaults, recorder: recorder)
        service.start()
        assignEverything(service)
        service.handle(.rotation(clockwise: true, steps: 2))
        XCTAssertEqual(feedback, 0, "off by default")
        service.settings.hapticFeedback = true
        service.handle(.rotation(clockwise: true, steps: 2))
        XCTAssertEqual(feedback, 1, "once per gesture, not per step")
        service.handle(.tap(.fourFingerTap, half: .left))
        XCTAssertEqual(feedback, 1, "nothing assigned, nothing felt")
        service.handle(.tap(.threeFingerTap, half: .left))
        XCTAssertEqual(feedback, 1, "a tap ends with the fingers lifted, where the trackpad cannot be felt")
        service.handle(.pinch(.close, fingers: 2))
        XCTAssertEqual(feedback, 2)
        service.trialMode = true
        service.handle(.pinch(.close, fingers: 2))
        XCTAssertEqual(feedback, 2, "a trial runs nothing, so nothing is felt")
        service.trialMode = false
        service.pause(for: .untilResumed)
        service.handle(.rotation(clockwise: true, steps: 1))
        XCTAssertEqual(feedback, 2, "nothing while paused")
        service.stopForModule()
    }

    func testAPauseEndsTrialModeAndShowsNoGestures() {
        let defaults = temporaryDefaults()
        let (service, _) = makeService(defaults)
        service.start()
        assignEverything(service)
        var shown = 0
        service.gestureObserver = { _ in shown += 1 }
        service.trialMode = true
        service.handle(.pinch(.close, fingers: 2))
        XCTAssertEqual(shown, 1)
        service.pause(for: .fifteenMinutes)
        XCTAssertFalse(service.trialMode)
        XCTAssertFalse(service.listening, "the recognizer the trial panel reads from is unsubscribed")
        service.handle(.pinch(.close, fingers: 2))
        XCTAssertEqual(shown, 1, "nothing is recognized while paused")
        service.resume()
        XCTAssertFalse(service.trialMode, "resuming does not bring a trial back by itself")
        service.stopForModule()
    }

    func testWholeSettingsChangesUndoAndRedo() {
        let defaults = temporaryDefaults()
        let (service, _) = makeService(defaults)
        let history = SettingsSnapshotUndo(\TrackpadGestureService.settings)
        let undo = UndoManager()
        undo.groupsByEvent = false
        let original = service.settings
        var recommended = original
        recommended.applyRecommended(systemSpacesSwipe: true)
        undo.beginUndoGrouping()
        history.replace(service, with: recommended, actionName: "Önerilen Ayarlar", undoManager: undo)
        undo.endUndoGrouping()
        XCTAssertEqual(service.settings, recommended)
        XCTAssertEqual(undo.undoActionName, "Önerilen Ayarlar")
        undo.undo()
        XCTAssertEqual(service.settings, original)
        XCTAssertEqual(TrackpadGestureSettings.load(from: defaults), original, "the undo is saved too")
        undo.redo()
        XCTAssertEqual(service.settings, recommended)
        undo.beginUndoGrouping()
        history.replace(service, with: TrackpadGestureSettings(), actionName: "Varsayılanlara Dön", undoManager: undo)
        undo.endUndoGrouping()
        XCTAssertEqual(service.settings, TrackpadGestureSettings())
        undo.undo()
        XCTAssertEqual(service.settings, recommended)
        XCTAssertFalse(history.replace(service, with: recommended, actionName: "x", undoManager: undo))
        XCTAssertFalse(undo.undoActionName == "x", "no change, no undo step")
        history.settingsChanged(service, undoManager: undo)
        XCTAssertTrue(undo.canRedo, "a change a step made keeps the history")

        // Reset, then an ordinary edit: undoing the reset would silently drop the edit, so the history ends.
        undo.beginUndoGrouping()
        history.replace(service, with: TrackpadGestureSettings(), actionName: "Varsayılanlara Dön", undoManager: undo)
        undo.endUndoGrouping()
        history.settingsChanged(service, undoManager: undo)
        XCTAssertTrue(undo.canUndo)
        service.settings.set(.init(.copy), for: .pinchOpen, application: nil)
        history.settingsChanged(service, undoManager: undo)
        XCTAssertFalse(undo.canUndo)
        XCTAssertEqual(service.settings.bindings[TrackpadGesture.pinchOpen.rawValue], .init(.copy))
    }

    /// The window has one undo stack: leaving the Trackpad page ends its history, so ⌘Z on the Mouse page undoes
    /// the Mouse change and never a Trackpad change that is no longer on screen.
    func testLeavingAPageEndsOnlyItsOwnHistory() {
        let (trackpad, _) = makeService(temporaryDefaults())
        let mouse = MouseButtonService(defaults: temporaryDefaults(), usesHardware: false)
        let trackpadHistory = SettingsSnapshotUndo(\TrackpadGestureService.settings)
        let mouseHistory = SettingsSnapshotUndo(\MouseButtonService.settings)
        let undo = UndoManager()
        undo.groupsByEvent = false
        var withProfile = mouse.settings
        withProfile.profiles["com.example.editor"] = [:]
        mouse.settings = withProfile

        var recommended = trackpad.settings
        recommended.applyRecommended(systemSpacesSwipe: true)
        undo.beginUndoGrouping()
        trackpadHistory.replace(trackpad, with: recommended, actionName: "Önerilen Ayarlar", undoManager: undo)
        undo.endUndoGrouping()
        trackpadHistory.pageLeft(trackpad, undoManager: undo)
        XCTAssertFalse(undo.canUndo, "the Trackpad step leaves with its page")

        var removed = withProfile
        removed.profiles["com.example.editor"] = nil
        undo.beginUndoGrouping()
        mouseHistory.replace(mouse, with: removed, actionName: "Profili Kaldır", undoManager: undo)
        undo.endUndoGrouping()
        XCTAssertEqual(undo.undoActionName, "Profili Kaldır")
        undo.undo()
        XCTAssertEqual(mouse.settings, withProfile, "the profile is back")
        XCTAssertEqual(trackpad.settings, recommended, "the Trackpad settings are untouched")
        undo.redo()
        XCTAssertEqual(mouse.settings, removed)

        trackpadHistory.pageLeft(trackpad, undoManager: undo)
        XCTAssertTrue(undo.canUndo, "leaving one page keeps the other page's steps")
        mouseHistory.pageLeft(mouse, undoManager: undo)
        XCTAssertFalse(undo.canUndo)
    }
}

/// The settings file as the page reads it.
final class TrackpadSettingsFileTests: XCTestCase {
    private func write(_ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("trackpad-\(UUID().uuidString).json")
        try data.write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testReadsAnExportAndRefusesOtherFiles() throws {
        var settings = TrackpadGestureSettings()
        settings.applyRecommended(systemSpacesSwipe: false)
        XCTAssertEqual(try TrackpadSettingsFile.read(write(TrackpadGestureSettingsDocument.encode(settings))), settings)
        XCTAssertThrowsError(try TrackpadSettingsFile.read(FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID()).json"))) {
            XCTAssertEqual($0 as? TrackpadGestureImportError, .unreadable)
        }
        let large = try write(Data(repeating: 0x20, count: TrackpadGestureSettingsDocument.maximumBytes + 10))
        XCTAssertThrowsError(try TrackpadSettingsFile.read(large)) { XCTAssertEqual($0 as? TrackpadGestureImportError, .tooLarge) }
        XCTAssertThrowsError(try TrackpadSettingsFile.read(write(Data("{}".utf8)))) {
            XCTAssertEqual($0 as? TrackpadGestureImportError, .notTrackpadSettings)
        }
    }
}

/// Command previews against the fake menu tree: nothing is pressed and no real app is read.
@MainActor
final class TrackpadCommandPreviewTests: XCTestCase {
    private typealias Item = AppCommandPerformerTests.FakeItem
    private let pid: pid_t = 4242

    private func menus() -> (AppCommandPerformerTests.FakeMenus, sidebar: Item) {
        let fake = AppCommandPerformerTests.FakeMenus()
        let sidebar = Item("Kenar Çubuğunu Göster")
        let menu = { (title: String, items: [Item]) in Item(title, [Item("", items)]) }
        fake.bars[pid] = Item("", [
            menu("Apple", []),
            menu("Görünüm", [menu("Gezginler", [Item("Hide Navigator", enabled: false)]), sidebar]),
            menu("Pencere", [Item("Show Next Tab", enabled: false)]),
        ])
        return (fake, sidebar)
    }

    func testThePreviewNamesTheMenuPathAndNeverPresses() {
        let (fake, sidebar) = menus()
        let resolver = AppMenuCommandResolver(access: fake)
        let target = AppCommandTarget(processID: pid, bundleID: "com.example.editor")
        XCTAssertEqual(resolver.preview(.leftSidebar, on: target), .menuItem(["Görünüm", "Kenar Çubuğunu Göster"]))
        XCTAssertEqual(sidebar.presses, 0)
        XCTAssertEqual(resolver.preview(.nextTab, on: target), .keys(.init(keyCode: 48, modifiers: .control)), "a disabled item falls back to ⌃⇥")
        XCTAssertEqual(resolver.preview(.rightSidebar, on: target), .notFound)
        XCTAssertEqual(TrackpadCommandPreviewState.resolved(.menuItem(["Görünüm", "Kenar Çubuğunu Göster"])).localizedText,
                       "Görünüm › Kenar Çubuğunu Göster")
    }

    func testANestedItemCarriesItsSubmenuInThePath() {
        let (fake, sidebar) = menus()
        sidebar.enabled = false
        fake.bars[pid]?.children[1].children[0].children[0].children[0].children[0].enabled = true
        let resolver = AppMenuCommandResolver(access: fake)
        XCTAssertEqual(resolver.preview(.leftSidebar, on: .init(processID: pid, bundleID: nil)), .menuItem(["Görünüm", "Gezginler", "Hide Navigator"]))
    }

    func testAnUnfinishedWalkIsNeverReportedAsMissing() {
        let (fake, _) = menus()
        for menu in fake.bars[pid]!.children.dropFirst() { menu.valid = false }
        let resolver = AppMenuCommandResolver(access: fake)
        let target = AppCommandTarget(processID: pid, bundleID: "com.example.editor")
        XCTAssertEqual(resolver.preview(.rightSidebar, on: target), .unreadable)
        XCTAssertEqual(resolver.preview(.nextTab, on: target), .unreadable)
        XCTAssertNil(TrackpadCommandPreviewState.resolved(.unreadable).localizedText, "nothing is said rather than a guess")
        XCTAssertNotNil(TrackpadCommandPreviewState.needsAccessibility.localizedText, "a missing permission is said, not left blank")
        XCTAssertEqual(resolver.preview(.leftSidebar, on: .init(processID: 1, bundleID: nil)), .unreadable, "no menu bar answered")
    }

    func testPresetsAndMacPocketItselfFollowTheRuntimeRules() {
        let (fake, _) = menus()
        let resolver = AppMenuCommandResolver(access: fake)
        XCTAssertEqual(resolver.preview(.leftSidebar, on: .init(processID: pid, bundleID: "com.microsoft.VSCode")), .keys(.init(keyCode: 11, modifiers: .command)))
        XCTAssertEqual(resolver.preview(.leftSidebar, on: .init(processID: pid, bundleID: nil, readsMenus: false)), .notFound,
                       "MacPocket's own menus are never read")
        XCTAssertEqual(fake.barReads, 0)
    }

    func testThePreviewerCachesPerProcessAndSaysWhenTheAppIsNotRunning() async {
        let calls = Counter()
        var clock = 100.0
        var running: pid_t? = 77
        let previewer = AppCommandPreviewer(resolve: { command, _ in
            calls.increment()
            return command == .rightSidebar ? .unreadable : .notFound
        }, runningProcess: { _ in running }, now: { clock })
        let first = await previewer.previews(for: "com.example.editor", commands: Set<AppCommand>([.leftSidebar, .rightSidebar]))
        XCTAssertEqual(first, [AppCommand.leftSidebar: TrackpadCommandPreviewState.resolved(.notFound), .rightSidebar: .resolved(.unreadable)])
        XCTAssertEqual(calls.value, 2)
        _ = await previewer.previews(for: "com.example.editor", commands: Set<AppCommand>([.leftSidebar, .rightSidebar]))
        XCTAssertEqual(calls.value, 3, "a found answer is kept, an unreadable one asked again")
        clock += AppCommandPreviewer.lifetime
        _ = await previewer.previews(for: "com.example.editor", commands: Set<AppCommand>([.leftSidebar]))
        XCTAssertEqual(calls.value, 4, "kept only for a while: titles change as a sidebar shows and hides")
        previewer.forget(processID: 77)
        XCTAssertEqual(previewer.cachedCount, 0)
        running = nil
        let closed = await previewer.previews(for: "com.example.editor", commands: Set<AppCommand>([.nextTab]))
        XCTAssertEqual(closed, [AppCommand.nextTab: TrackpadCommandPreviewState.notRunning])
        XCTAssertEqual(closed[.nextTab]?.localizedText, "Uygulama açıkken gösterilir")
        XCTAssertEqual(calls.value, 4)
        let none = await previewer.previews(for: "com.example.editor", commands: [])
        XCTAssertTrue(none.isEmpty)
    }

    func testAServiceWithoutHardwareNeverPreviews() async {
        let service = TrackpadGestureService(defaults: temporaryDefaults(), usesHardware: false)
        let previews = await service.commandPreviewer.previews(for: "com.apple.Safari", commands: Set<AppCommand>([.nextTab]))
        XCTAssertTrue(previews.isEmpty)
    }
}
