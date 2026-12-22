import Carbon.HIToolbox
import XCTest
import MacPocketCore
import MacPocketUI
@testable import MacPocketApp

/// While any shortcut recorder listens, MacPocket's global shortcuts give their keys back and come back when it ends,
/// and Settings › Kısayollar keeps listing them meanwhile.
@MainActor final class ShortcutRecordingSuspensionTests: XCTestCase {
    private let clipboardKeys = KeyCombo(keyCode: 9, modifiers: [.command, .shift])
    private var events: [String] = []

    private func makeRecording(_ registry: PocketShortcutRegistry, system: [SystemShortcuts.Shortcut] = []) -> PocketShortcutRecording {
        PocketShortcutRecording(registry: registry, suspendHotKeys: { [unowned self] in events.append("suspend") },
                                resumeHotKeys: { [unowned self] in events.append("resume") }, systemShortcuts: { system })
    }

    func testOneRecordingSuspendsAndItsEndRestores() {
        let recording = makeRecording(PocketShortcutRegistry())
        var switcher: [Bool] = []
        let subscription = recording.switcherSuspended.sink { switcher.append($0) }
        defer { subscription.cancel() }
        let id = UUID()
        recording.began(id)
        XCTAssertTrue(recording.isSuspended)
        XCTAssertEqual(events, ["suspend"])
        recording.ended(id)
        XCTAssertFalse(recording.isSuspended)
        XCTAssertEqual(events, ["suspend", "resume"])
        XCTAssertEqual(switcher, [false, true, false])
    }

    func testASecondRecorderTakingOverKeepsTheShortcutsSuspended() {
        let recording = makeRecording(PocketShortcutRegistry())
        let first = UUID(), second = UUID()
        recording.began(first)
        // The new recorder begins before the old one hears that it must stop.
        recording.began(second)
        recording.ended(first)
        XCTAssertEqual(events, ["suspend"], "no moment with the shortcuts back between two recorders")
        recording.ended(first)
        XCTAssertTrue(recording.isSuspended, "a repeated end of a finished recorder changes nothing")
        recording.ended(second)
        XCTAssertEqual(events, ["suspend", "resume"])
    }

    func testLeavingTheAppRestoresEverything() {
        let recording = makeRecording(PocketShortcutRegistry())
        recording.began(UUID())
        recording.began(UUID())
        recording.endAll()
        XCTAssertFalse(recording.isSuspended)
        XCTAssertEqual(events, ["suspend", "resume"])
        recording.endAll()
        XCTAssertEqual(events, ["suspend", "resume"])
    }

    func testTheListHoldsStillWhileSuspendedAndTakesTheChangesAfter() {
        let registry = PocketShortcutRegistry()
        registry.record(.clipboard, combo: clipboardKeys, registered: true)
        registry.record(.windowSwitcher(index: 0), combo: KeyCombo(keyCode: 48, modifiers: .option), registered: true)
        let before = registry.entries
        let recording = makeRecording(registry)
        let id = UUID()
        recording.began(id)
        registry.remove("clipboard")
        registry.replace(prefix: PocketShortcutOwner.windowSwitcherPrefix, with: [])
        XCTAssertEqual(registry.entries, before, "Settings › Kısayollar does not flicker")
        XCTAssertEqual(recording.clash(for: clipboardKeys), .pocket(PocketShortcutOwner.clipboard.title),
                       "a shortcut that stepped aside can still be named")
        registry.record(.shelf, combo: clipboardKeys, registered: true)
        recording.ended(id)
        XCTAssertEqual(Set(registry.entries.keys), ["shelf"])
    }

    func testAShortcutRegisteredDuringTheRecordingCanBeNamed() {
        let registry = PocketShortcutRegistry()
        registry.hold()
        registry.record(.shelf, combo: clipboardKeys, registered: true)
        XCTAssertEqual(registry.owner(of: clipboardKeys)?.id, "shelf")
        XCTAssertNil(registry.entries["shelf"], "the published list still holds still")
        registry.release()
    }

    func testStartingARecordingTellsTheAppBeforeTheOtherRecordersStop() {
        @MainActor final class Calls { var list: [String] = [] }
        let calls = Calls()
        let support = KeyComboRecordingSupport(clash: { _ in nil }, toolUsing: { _ in nil }, began: { _ in calls.list.append("began") },
                                               ended: { _ in calls.list.append("ended") })
        let id = UUID()
        let observer = NotificationCenter.default.addObserver(forName: KeyComboRecordingSupport.recordingBegan, object: nil, queue: nil) { notice in
            let matches = notice.object as? UUID == id
            MainActor.assumeIsolated { if matches { calls.list.append("notice") } }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        support.begin(id)
        XCTAssertEqual(calls.list, ["began", "notice"])
    }

    func testClashNamesAnotherToolBeforeMacOS() {
        let registry = PocketShortcutRegistry()
        let spotlight = KeyCombo(keyCode: 49, modifiers: .command)
        registry.record(.clipboard, combo: clipboardKeys, registered: true)
        registry.record(.shelf, combo: KeyCombo(keyCode: 3, modifiers: .command), registered: false)
        let recording = makeRecording(registry, system: [.init(id: 64, combo: spotlight), .init(id: 999, combo: clipboardKeys)])
        XCTAssertEqual(recording.clash(for: clipboardKeys), .pocket(PocketShortcutOwner.clipboard.title))
        XCTAssertEqual(recording.clash(for: spotlight), .system)
        XCTAssertNil(recording.clash(for: KeyCombo(keyCode: 3, modifiers: .command)), "a shortcut macOS refused holds no keys")
        XCTAssertNil(recording.clash(for: KeyCombo(keyCode: 4, modifiers: .command)))
    }
}

/// `PocketGlobalHotKey` gives its keys back during a suspension and takes them again after, through fake Carbon calls.
@MainActor final class PocketGlobalHotKeySuspensionTests: XCTestCase {
    private var held: [UInt32: KeyCombo] = [:]
    private var refused: Set<KeyCombo> = []

    private var registration: PocketGlobalHotKey.Registration {
        PocketGlobalHotKey.Registration(register: { [unowned self] combo, id in
            guard !refused.contains(combo) else { return nil }
            held[id.id] = combo
            return EventHotKeyRef(bitPattern: Int(id.id) + 0x100)
        }, unregister: { [unowned self] reference in
            held[UInt32(Int(bitPattern: reference) - 0x100)] = nil
        })
    }

    override func setUp() async throws {
        let registry = PocketShortcutRegistry.shared
        let saved = registry.entries
        addTeardownBlock { @MainActor in
            PocketGlobalHotKey.resumeAll()
            registry.replace(prefix: "", with: Array(saved.values))
        }
    }

    func testSuspensionGivesTheKeysBackAndResumeTakesThemAgain() {
        let keys = KeyCombo(keyCode: 9, modifiers: [.command, .shift])
        let hotKey = PocketGlobalHotKey(owner: .clipboard, registration: registration) {}
        defer { hotKey.unregister() }
        XCTAssertTrue(hotKey.register(keys))
        XCTAssertEqual(Array(held.values), [keys])
        PocketGlobalHotKey.suspendAll()
        XCTAssertTrue(held.isEmpty, "the recorder sees the press")
        XCTAssertEqual(hotKey.registered, keys)
        XCTAssertEqual(PocketShortcutRegistry.shared.entries["clipboard"]?.registered, true)
        PocketGlobalHotKey.resumeAll()
        XCTAssertEqual(Array(held.values), [keys])
    }

    func testRegisteringWhileSuspendedWaitsForTheEnd() {
        let keys = KeyCombo(keyCode: 1, modifiers: [.command, .option])
        let hotKey = PocketGlobalHotKey(owner: .shelf, registration: registration) {}
        defer { hotKey.unregister() }
        PocketGlobalHotKey.suspendAll()
        XCTAssertTrue(hotKey.register(keys))
        XCTAssertTrue(held.isEmpty)
        PocketGlobalHotKey.resumeAll()
        XCTAssertEqual(Array(held.values), [keys])
    }

    func testRegisteringRefusedKeysWhileSuspendedReportsTheRefusal() {
        let keys = KeyCombo(keyCode: 3, modifiers: [.command, .option])
        let hotKey = PocketGlobalHotKey(owner: .menuBarOrganizer, registration: registration) {}
        defer { hotKey.unregister() }
        PocketGlobalHotKey.suspendAll()
        refused = [keys]
        XCTAssertFalse(hotKey.register(keys), "the owner shows its own warning at once")
        XCTAssertTrue(held.isEmpty)
        XCTAssertEqual(PocketShortcutRegistry.shared.entries["menu-bar-organizer"]?.registered, false)
        refused = []
        XCTAssertTrue(hotKey.register(keys))
        XCTAssertTrue(held.isEmpty, "keys that macOS accepts are still taken only when the recording ends")
        PocketGlobalHotKey.resumeAll()
        XCTAssertEqual(Array(held.values), [keys])
    }

    func testKeysRefusedAfterTheSuspensionAreListedAsNotWorking() {
        let keys = KeyCombo(keyCode: 2, modifiers: [.command, .option])
        let hotKey = PocketGlobalHotKey(owner: .commandBar, registration: registration) {}
        defer { hotKey.unregister() }
        XCTAssertTrue(hotKey.register(keys))
        PocketGlobalHotKey.suspendAll()
        refused = [keys]
        PocketGlobalHotKey.resumeAll()
        XCTAssertTrue(held.isEmpty)
        XCTAssertEqual(PocketShortcutRegistry.shared.entries["command-bar"]?.registered, false)
        refused = []
        XCTAssertTrue(hotKey.register(keys), "registering the same keys again tries once more")
        XCTAssertEqual(Array(held.values), [keys])
    }
}
