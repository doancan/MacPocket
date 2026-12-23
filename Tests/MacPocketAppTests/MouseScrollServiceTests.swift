import SwiftUI
import AppKit
import MacPocketCore
import XCTest
@testable import MacPocketApp
import MacPocketTestSupport

/// Fare Kaydırma once checked Accessibility only on start, on a settings change and when MacPocket came to the front,
/// and dropped a refused event tap without a word. These tests never touch real input: the tap is a fake.
@MainActor
final class MouseScrollServiceTests: XCTestCase {
    @MainActor private final class Fixture {
        var trusted = false
        var installs = 0
        var installSucceeds = true
    }

    private func service(_ fixture: Fixture) -> MouseScrollService {
        let defaults = temporaryDefaults()
        var settings = MouseScrollSettings.load(from: defaults)
        settings.enabled = true
        settings.save(to: defaults)
        return MouseScrollService(defaults: defaults, isTrusted: { fixture.trusted },
                                  tapInstaller: { _ in fixture.installs += 1; return fixture.installSucceeds })
    }

    func testAccessibilityGrantedInTheBackgroundTakesEffectWithoutActivatingMacPocket() {
        let fixture = Fixture()
        let service = service(fixture)
        service.start()
        defer { service.stopForModule() }
        XCTAssertEqual(fixture.installs, 0, "no tap without permission")

        fixture.trusted = true
        let installed = expectation(description: "tap installed")
        let poll = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
            MainActor.assumeIsolated { if fixture.installs > 0 { installed.fulfill() } }
        }
        defer { poll.invalidate() }
        wait(for: [installed], timeout: 3)
    }

    func testARefusedTapIsReportedAndRetried() {
        let fixture = Fixture()
        fixture.trusted = true
        fixture.installSucceeds = false
        let service = service(fixture)
        service.start()
        defer { service.stopForModule() }
        XCTAssertNotNil(service.failure)
        XCTAssertEqual(fixture.installs, 1)

        service.configureTap()
        XCTAssertEqual(fixture.installs, 1, "the periodic check does not hammer a refused tap")

        fixture.installSucceeds = true
        service.retry()
        XCTAssertNil(service.failure)
        XCTAssertEqual(fixture.installs, 2)
    }

    func testTurningTheToolOffClearsTheFailure() {
        let fixture = Fixture()
        fixture.trusted = true
        fixture.installSucceeds = false
        let service = service(fixture)
        service.start()
        XCTAssertNotNil(service.failure)
        service.stopForModule()
        XCTAssertNil(service.failure)
    }

    func testAChosenDirectionRunsTheTapWithoutTheWheelSettings() {
        let fixture = Fixture()
        fixture.trusted = true
        let defaults = temporaryDefaults()
        let service = MouseScrollService(defaults: defaults, isTrusted: { fixture.trusted },
                                         tapInstaller: { _ in fixture.installs += 1; return true }, systemNatural: { true })
        service.start()
        defer { service.stopForModule() }
        XCTAssertEqual(fixture.installs, 0, "following macOS needs no tap")
        service.settings.mouseDirection = .standard
        XCTAssertFalse(service.settings.enabled)
        XCTAssertEqual(fixture.installs, 1)
        service.settings.mouseDirection = nil
        service.configureTap()
        XCTAssertEqual(fixture.installs, 1, "back to macOS's setting wants no tap")
    }

    func testADirectionInOneAppRunsTheTap() {
        let fixture = Fixture()
        fixture.trusted = true
        let service = service(fixture)
        service.settings.enabled = false
        service.start()
        defer { service.stopForModule() }
        XCTAssertFalse(service.tapActive)
        service.settings.profiles["com.example.editor"] = .init()
        XCTAssertFalse(service.tapActive)
        service.settings.profiles["com.example.editor"]?.mouseDirection = .standard
        XCTAssertTrue(service.tapActive)
    }

    /// Both tabs edit one list: an undo brings back both parts of a removed profile.
    func testRemovingAProfileIsUndoneInBothServices() {
        let defaults = temporaryDefaults()
        let scrolling = MouseScrollService(defaults: defaults, isTrusted: { false }, tapInstaller: { _ in false })
        let buttons = MouseButtonService(defaults: defaults, usesHardware: false)
        let profiles = MouseAppProfiles(buttons: buttons, scrolling: scrolling)
        let history = SettingsSnapshotUndo(\MouseAppProfiles.forScrolling)
        let undoManager = UndoManager()
        var changes = 0
        let subscription = profiles.objectWillChange.sink { changes += 1 }
        defer { subscription.cancel() }
        buttons.settings.profiles["app"] = ["3": .init(.copy)]
        scrolling.settings.profiles["app"] = .init()
        scrolling.settings.profiles["app"]?.smooth = true
        XCTAssertGreaterThanOrEqual(changes, 2, "the list follows both services")
        let before = profiles.forScrolling
        var removed = before
        removed.profiles["app"] = nil
        history.replace(profiles, with: removed, actionName: "Remove", undoManager: undoManager)
        XCTAssertNil(MouseButtonSettings.load(from: defaults).profiles["app"])
        XCTAssertNil(MouseScrollSettings.load(from: defaults).profiles["app"])
        undoManager.undo()
        XCTAssertEqual(profiles.forScrolling, before)
        XCTAssertEqual(MouseScrollSettings.load(from: defaults).profiles["app"]?.smooth, true)
    }

    /// An import may remove the edited app's last trace in the other tab's settings; the tab must not go on editing it.
    func testARemovedAppIsDeselectedWhicheverSettingsHeldIt() {
        let defaults = temporaryDefaults()
        let scrolling = MouseScrollService(defaults: defaults, isTrusted: { false }, tapInstaller: { _ in false })
        let buttons = MouseButtonService(defaults: defaults, usesHardware: false)
        let profiles = MouseAppProfiles(buttons: buttons, scrolling: scrolling)
        @MainActor final class Selection { var application: String? = "app" }
        func deselects(_ selection: Selection, _ view: some View, _ change: () -> Void) -> Bool {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 900), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: view)
            window.contentView?.layoutSubtreeIfNeeded()
            defer { window.contentView = nil }
            change()
            let deadline = Date().addingTimeInterval(3)
            while selection.application != nil, Date() < deadline {
                window.contentView?.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            return selection.application == nil
        }
        buttons.settings.profiles["app"] = ["3": .init(.copy)]
        let onScrolling = Selection()
        XCTAssertTrue(deselects(onScrolling, MouseScrollView(profiles: profiles, application: Binding(get: { onScrolling.application }, set: { onScrolling.application = $0 }))) {
            buttons.settings.profiles["app"] = nil
        })
        scrolling.settings.excludedBundleIDs = ["app"]
        let onButtons = Selection()
        XCTAssertTrue(deselects(onButtons, MouseButtonsView(profiles: profiles, application: Binding(get: { onButtons.application }, set: { onButtons.application = $0 }))) {
            scrolling.settings.excludedBundleIDs = []
        })
    }

    func testAStoppedModuleWantsNoTap() {
        let fixture = Fixture()
        fixture.trusted = true
        let defaults = temporaryDefaults()
        var settings = MouseScrollSettings()
        settings.trackpadDirection = .standard
        settings.save(to: defaults)
        let service = MouseScrollService(defaults: defaults, isTrusted: { fixture.trusted },
                                         tapInstaller: { _ in fixture.installs += 1; return true }, systemNatural: { true })
        service.start()
        XCTAssertEqual(fixture.installs, 1)
        service.stopForModule()
        service.configureTap()
        XCTAssertEqual(fixture.installs, 1, "nothing of the direction outlives the module")
    }
}

/// The reversal is checked on events built in memory and read back the way apps read them; nothing is posted.
final class ScrollEventReversalTests: XCTestCase {
    private func event(vertical: Int32, horizontal: Int32, continuous: Bool) throws -> CGEvent {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: continuous ? .pixel : .line, wheelCount: 2,
                                          wheel1: vertical, wheel2: horizontal, wheel3: 0))
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: continuous ? 1 : 0)
        return event
    }

    func testEveryDeltaAppsReadIsNegatedOnBothAxes() throws {
        for continuous in [true, false] {
            let original = try event(vertical: 7, horizontal: -3, continuous: continuous)
            let reversed = try XCTUnwrap(original.copy())
            MouseScrollService.reverse(reversed)
            for field in [CGEventField.scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2, .scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2] {
                XCTAssertEqual(reversed.getIntegerValueField(field), -original.getIntegerValueField(field), "\(field) continuous \(continuous)")
            }
            for field in [CGEventField.scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2] {
                XCTAssertEqual(reversed.getDoubleValueField(field), -original.getDoubleValueField(field), "\(field) continuous \(continuous)")
            }
            let before = try XCTUnwrap(NSEvent(cgEvent: original)), after = try XCTUnwrap(NSEvent(cgEvent: reversed))
            XCTAssertEqual(after.scrollingDeltaY, -before.scrollingDeltaY)
            XCTAssertEqual(after.scrollingDeltaX, -before.scrollingDeltaX)
            XCTAssertEqual(after.deltaY, -before.deltaY)
            XCTAssertNotEqual(after.isDirectionInvertedFromDevice, before.isDirectionInvertedFromDevice,
                              "apps that undo natural scrolling for their own controls see the new direction")
        }
    }

    func testAWheelRewriteKnowsWhichAxesItTurned() {
        XCTAssertTrue(MouseScrollService.opposite(-3, 1))
        XCTAssertTrue(MouseScrollService.opposite(3, -1))
        XCTAssertFalse(MouseScrollService.opposite(3, 1))
        XCTAssertFalse(MouseScrollService.opposite(0, 1), "an axis the rewrite emptied is not turned")
        XCTAssertFalse(MouseScrollService.opposite(3, 0), "⇧ moving a notch sideways is not a turn")
    }

    func testPhasesAreLeftAsTheyWere() throws {
        let original = try event(vertical: 4, horizontal: 0, continuous: true)
        original.setIntegerValueField(.scrollWheelEventScrollPhase, value: 2)
        original.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 0)
        MouseScrollService.reverse(original)
        XCTAssertEqual(original.getIntegerValueField(.scrollWheelEventScrollPhase), 2)
        XCTAssertEqual(original.getIntegerValueField(.scrollWheelEventMomentumPhase), 0)
    }

    func testReversingTwiceRestoresTheEvent() throws {
        let original = try event(vertical: 5, horizontal: 2, continuous: true)
        let twice = try XCTUnwrap(original.copy())
        MouseScrollService.reverse(twice)
        MouseScrollService.reverse(twice)
        let before = try XCTUnwrap(NSEvent(cgEvent: original)), after = try XCTUnwrap(NSEvent(cgEvent: twice))
        XCTAssertEqual(after.scrollingDeltaY, before.scrollingDeltaY)
        XCTAssertEqual(after.isDirectionInvertedFromDevice, before.isDirectionInvertedFromDevice)
    }

    func testAnEventPostedByAnAppHasNoSender() throws {
        XCTAssertEqual(PointerSenderDirectory(access: HIDEventAccess()).origin(of: try event(vertical: 1, horizontal: 0, continuous: true)),
                       HIDEventAccess().readsSender ? .posted : .unreadable)
    }
}

/// The tap thread's handler, fed events built in memory with a made-up origin; nothing is posted, no tap is created.
final class MouseScrollTapHandlerTests: XCTestCase {
    private final class Box: @unchecked Sendable {
        var origin: PointerEventOrigin = .trackpad
        var claimed = false
        var glides: [MouseScrollTapHandler.GlideRequest] = []
    }

    private func handler(_ box: Box, trackpad: ScrollDirection? = .standard, mouse: ScrollDirection? = nil,
                         frontmost: String? = nil, excluded: [String] = [],
                         adjust: (inout MouseScrollSettings) -> Void = { _ in }) -> MouseScrollTapHandler {
        let handler = MouseScrollTapHandler(origin: { _ in box.origin }, claimed: { _ in box.claimed },
                                            negateHIDScroll: { _, _, _ in }) { box.glides.append($0) }
        var settings = MouseScrollSettings()
        settings.trackpadDirection = trackpad
        settings.mouseDirection = mouse
        settings.excludedBundleIDs = excluded
        adjust(&settings)
        handler.publish(.init(settings: settings, frontmost: frontmost))
        return handler
    }

    /// A continuous event as macOS delivers it with natural scrolling on.
    private func scroll(_ delta: Int32, scroll: Int64 = 0, momentum: Int64 = 0, continuous: Bool = true) throws -> CGEvent {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: continuous ? .pixel : .line, wheelCount: 1,
                                          wheel1: delta, wheel2: 0, wheel3: 0))
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: continuous ? 1 : 0)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: scroll)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        if let flag = MouseScrollService.invertedFromDeviceField { event.setIntegerValueField(flag, value: 1) }
        return event
    }

    private func delta(_ event: CGEvent?) throws -> Int64 { try XCTUnwrap(event).getIntegerValueField(.scrollWheelEventPointDeltaAxis1) }

    func testATrackpadGestureIsTurnedOnTheTapThreadThroughItsMomentum() throws {
        let box = Box()
        let handler = handler(box)
        XCTAssertLessThan(try delta(handler.handle(.scrollWheel, try scroll(5, scroll: 1), proxy: nil)), 0)
        // The choice changes in the middle of the glide; the gesture keeps its decision.
        handler.publish(.init(settings: MouseScrollSettings(), frontmost: nil))
        XCTAssertLessThan(try delta(handler.handle(.scrollWheel, try scroll(5, momentum: 2), proxy: nil)), 0)
        XCTAssertGreaterThan(try delta(handler.handle(.scrollWheel, try scroll(5, scroll: 1), proxy: nil)), 0, "the next touch follows macOS")
        XCTAssertTrue(box.glides.isEmpty)
    }

    func testMagicMouseFollowsTheMouseChoice() throws {
        let box = Box()
        box.origin = .mouse
        let handler = handler(box, trackpad: nil, mouse: .natural)
        XCTAssertGreaterThan(try delta(handler.handle(.scrollWheel, try scroll(5, scroll: 1), proxy: nil)), 0, "already natural")
    }

    func testAnExcludedAppKeepsMacOSDirection() throws {
        let box = Box()
        let handler = handler(box, frontmost: "com.example.game", excluded: ["com.example.game"])
        XCTAssertGreaterThan(try delta(handler.handle(.scrollWheel, try scroll(5, scroll: 1), proxy: nil)), 0)
    }

    func testANotchIsRewrittenToLinesOnTheTapThread() throws {
        let box = Box()
        let handler = handler(box, trackpad: nil) { $0.enabled = true; $0.linesPerNotch = 5 }
        let notch = Lent(try scroll(1, continuous: false))
        let lines = try offMain { handler.handle(.scrollWheel, notch.event, proxy: nil)?.getIntegerValueField(.scrollWheelEventDeltaAxis1) }
        XCTAssertEqual(lines, 5)
        XCTAssertTrue(box.glides.isEmpty)
    }

    func testASmoothNotchIsDroppedForAGlideOnTheMainActor() throws {
        let box = Box()
        let handler = handler(box, trackpad: nil) { $0.enabled = true; $0.smooth = true; $0.linesPerNotch = 3 }
        let notch = Lent(try scroll(1, continuous: false))
        XCTAssertNil(try offMain { handler.handle(.scrollWheel, notch.event, proxy: nil) == nil ? nil : 0 })
        XCTAssertEqual(box.glides, [.add(vertical: 3 * MouseScrollSettings.pointsPerLine, horizontal: 0)])
    }

    func testAClaimedNotchPassesAndEndsTheGlide() throws {
        let box = Box()
        box.claimed = true
        let handler = handler(box, trackpad: nil) { $0.enabled = true; $0.smooth = true }
        XCTAssertNotNil(handler.handle(.scrollWheel, try scroll(1, continuous: false), proxy: nil))
        XCTAssertEqual(box.glides, [.stop])
    }

    func testTheFrontAppsOwnSettingsActOnANotch() throws {
        let box = Box()
        let own: (inout MouseScrollSettings) -> Void = {
            $0.enabled = true
            $0.linesPerNotch = 2
            $0.profiles["com.example.editor"] = .init()
            $0.profiles["com.example.editor"]?.linesPerNotch = 7
        }
        func lines(in app: String) throws -> Int64? {
            handler(box, trackpad: nil, frontmost: app, adjust: own)
                .handle(.scrollWheel, try scroll(1, continuous: false), proxy: nil)?.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        }
        XCTAssertEqual(try lines(in: "com.example.editor"), 7)
        XCTAssertEqual(try lines(in: "com.example.other"), 2)
    }

    func testTheFrontAppsOwnDirectionActsOnATrackpadGesture() throws {
        let box = Box()
        let own: (inout MouseScrollSettings) -> Void = {
            $0.profiles["com.example.editor"] = .init()
            $0.profiles["com.example.editor"]?.trackpadDirection = .system
        }
        let here = handler(box, frontmost: "com.example.editor", adjust: own), elsewhere = handler(box, frontmost: "other", adjust: own)
        XCTAssertGreaterThan(try delta(here.handle(.scrollWheel, try scroll(5, scroll: 1), proxy: nil)), 0, "as macOS has it")
        XCTAssertLessThan(try delta(elsewhere.handle(.scrollWheel, try scroll(5, scroll: 1), proxy: nil)), 0)
    }

    /// The tap reads only the resolved copy, so no event searches the profiles or the list of switched-off apps.
    func testTheSnapshotIsResolvedBeforeAnyEvent() {
        var settings = MouseScrollSettings()
        settings.excludedBundleIDs = ["off"]
        settings.profiles["off"] = .init()
        settings.profiles["off"]?.smooth = true
        let snapshot = MouseScrollTapHandler.Snapshot(settings: settings, frontmost: "off")
        XCTAssertTrue(snapshot.excluded)
        XCTAssertTrue(snapshot.settings.smooth)
        XCTAssertTrue(snapshot.settings.profiles.isEmpty)
    }

    func testAnExcludedAppKeepsItsNotches() throws {
        let box = Box()
        let handler = handler(box, trackpad: nil, frontmost: "com.example.game", excluded: ["com.example.game"]) { $0.enabled = true; $0.smooth = true }
        XCTAssertEqual(try delta(handler.handle(.scrollWheel, try scroll(1, continuous: false), proxy: nil)), 
                       try delta(try scroll(1, continuous: false)))
        XCTAssertTrue(box.glides.isEmpty)
    }

    func testMarkedGlideFramesPass() throws {
        let box = Box()
        let handler = handler(box, trackpad: nil) { $0.enabled = true; $0.smooth = true }
        let glide = try scroll(3, continuous: false)
        glide.setIntegerValueField(.eventSourceUserData, value: MouseScrollService.marker)
        XCTAssertNotNil(handler.handle(.scrollWheel, glide, proxy: nil))
        XCTAssertTrue(box.glides.isEmpty)
    }

    /// Handed to the other thread while this one waits for it.
    private final class Lent: @unchecked Sendable {
        let event: CGEvent
        init(_ event: CGEvent) { self.event = event }
    }

    private final class Answer: @unchecked Sendable { var value: Int64?? }

    /// Runs `body` on another thread while the main thread waits: a handler that needed the main thread would never
    /// finish.
    private func offMain(_ body: @escaping @Sendable () -> Int64?) throws -> Int64? {
        let answer = Answer()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInteractive).async {
            answer.value = .some(body())
            done.signal()
        }
        XCTAssertEqual(done.wait(timeout: .now() + 2), .success, "the tap thread waited for the main thread")
        return try XCTUnwrap(answer.value)
    }
}
