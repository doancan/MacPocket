import AppKit
import CoreAudio
import MacPocketCore
import Observation
import Synchronization
import SwiftUI
import XCTest
@testable import MacPocketApp

private final class PollingStubPath: MixerAudioPath, Sendable {
    let gain: AudioRenderGain
    var needsRebuild: Bool { false }
    var progress: (capture: UInt64, output: UInt64)? { (1, 1) }
    init(_ gain: AudioRenderGain) { self.gain = gain }
    func invalidate() {}
}

private final class GlitchingStubPath: MixerAudioPath, Sendable {
    let gain: AudioRenderGain
    var needsRebuild: Bool { false }
    var progress: (capture: UInt64, output: UInt64)? { (1, 1) }
    var glitches: (underruns: UInt64, resyncs: UInt64)? { (3, 1) }
    init(_ gain: AudioRenderGain) { self.gain = gain }
    func invalidate() {}
}

/// The mixer reads Core Audio every second only while its page is open or a tap needs watching.
@MainActor
final class VolumeMixerPollingTests: XCTestCase {
    private let speakers = MixerDeviceState(device: AudioOutputDevice(objectID: 10, uid: "test.speakers", name: "Speakers", kind: .builtIn),
                                            sampleRate: 48_000, channels: 2, formats: [])
    private let player = AudioApp(bundleID: "com.example.player", name: "Player", processes: [.init(object: 100, pid: 9_001)],
                                  launchTime: 1, playing: true, sourceDevices: [10])

    private func service(apps: [AudioApp], entries: [String: VolumeMixerSettings.Entry]) -> VolumeMixerService {
        let defaults = temporaryDefaults()
        var settings = VolumeMixerSettings()
        settings.entries = entries
        settings.save(to: defaults)
        let inventory = MixerInventory(apps: apps, devices: [speakers], defaultUID: speakers.device.uid)
        let service = VolumeMixerService(defaults: defaults, observesHardware: false, readInventory: { _ in inventory },
                                         buildPath: { _, gain, _ in PollingStubPath(gain) })
        addTeardownBlock { @MainActor in service.stopForModule() }
        return service
    }

    private func eventually(_ condition: () -> Bool) async throws -> Bool {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        return condition()
    }

    func testAChangedAppThatIsNotRunningKeepsNoTimerWhileThePageIsClosed() async throws {
        let service = service(apps: [], entries: ["com.example.quit": .init(volume: 0.8)])
        service.start()
        let loaded = try await eventually { service.moduleDiagnosticResources["inventoryRead"] == 0 && service.devices.count == 1 }
        XCTAssertTrue(loaded)
        XCTAssertEqual(service.moduleDiagnosticResources["timer"], 0)
    }

    func testARunningTapKeepsItsHealthCheckAndStopsItWhenReset() async throws {
        let service = service(apps: [player], entries: [player.id: .init(volume: 0.5)])
        service.start()
        let active = try await eventually { service.states[self.player.id] == .active }
        XCTAssertTrue(active)
        XCTAssertEqual(service.moduleDiagnosticResources["timer"], 1)
        service.reset(player.id)
        let released = try await eventually { service.moduleDiagnosticResources["releasing"] == 0 && service.states[self.player.id] == .native }
        XCTAssertTrue(released)
        XCTAssertEqual(service.moduleDiagnosticResources["timer"], 0)
    }

    func testDiagnosticsReportTheRunningTapsUnderrunsAndResyncs() async throws {
        let second = AudioApp(bundleID: "com.example.second", name: "Second", processes: [.init(object: 101, pid: 9_002)],
                              launchTime: 1, playing: true, sourceDevices: [10])
        let defaults = temporaryDefaults()
        var settings = VolumeMixerSettings()
        settings.entries = [player.id: .init(volume: 0.5), second.id: .init(volume: 0.7)]
        settings.save(to: defaults)
        let inventory = MixerInventory(apps: [player, second], devices: [speakers], defaultUID: speakers.device.uid)
        let service = VolumeMixerService(defaults: defaults, observesHardware: false, readInventory: { _ in inventory },
                                         buildPath: { _, gain, _ in GlitchingStubPath(gain) })
        addTeardownBlock { @MainActor in service.stopForModule() }
        XCTAssertEqual(service.moduleDiagnosticResources["underruns"], 0)
        service.start()
        let active = try await eventually { service.moduleDiagnosticResources["taps"] == 2 }
        XCTAssertTrue(active)
        XCTAssertEqual(service.moduleDiagnosticResources["underruns"], 6)
        XCTAssertEqual(service.moduleDiagnosticResources["resyncs"], 2)
        service.reset(player.id)
        service.reset(second.id)
        let released = try await eventually { service.moduleDiagnosticResources["taps"] == 0 }
        XCTAssertTrue(released)
        XCTAssertEqual(service.moduleDiagnosticResources["underruns"], 0)
    }

    /// Every app launch and audio change asks for a read; with no view open and nothing changed nobody uses it.
    func testNothingIsReadUntilAViewOpensOrAnAppIsChanged() async throws {
        let reads = Mutex(0)
        let inventory = MixerInventory(apps: [player], devices: [speakers], defaultUID: speakers.device.uid)
        let service = VolumeMixerService(defaults: temporaryDefaults(), observesHardware: false, readInventory: { _ in
            reads.withLock { $0 += 1 }
            return inventory
        }, buildPath: { _, gain, _ in PollingStubPath(gain) })
        addTeardownBlock { @MainActor in service.stopForModule() }
        service.start()
        XCTAssertEqual(service.moduleDiagnosticResources["inventoryRead"], 0)
        XCTAssertFalse(service.refreshing)
        XCTAssertEqual(reads.withLock { $0 }, 0)

        // What an import of the settings does, with every view closed.
        service.settings.entries[player.id] = .init(volume: 0.5)
        let active = try await eventually { service.states[self.player.id] == .active }
        XCTAssertTrue(active, "a changed app was not tapped")
        service.reset(player.id)
        let released = try await eventually { service.moduleDiagnosticResources["releasing"] == 0 && service.moduleDiagnosticResources["inventoryRead"] == 0 }
        XCTAssertTrue(released)

        let before = reads.withLock { $0 }
        service.setViewVisible(true)
        let read = try await eventually { reads.withLock { $0 } > before }
        XCTAssertTrue(read, "opening the page did not read")
    }

    /// A page in a window that is minimized, covered or not on screen is not being looked at.
    func testAPageNobodySeesKeepsNoTimer() async throws {
        let service = service(apps: [player], entries: [:])
        service.start()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: VolumeMixerView(service: service, showsMonitor: false))
        window.layoutIfNeeded()
        for _ in 0..<20 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(service.moduleDiagnosticResources["timer"], 0)
        window.contentViewController = nil
        window.close()
    }

    func testThePageKeepsTheTimerUntilItCloses() async throws {
        let service = service(apps: [player], entries: [:])
        service.start()
        service.setViewVisible(true)
        XCTAssertEqual(service.moduleDiagnosticResources["timer"], 1)
        service.setViewVisible(false)
        XCTAssertEqual(service.moduleDiagnosticResources["timer"], 0)
    }

    /// The page and the menu bar's Sound tab can be open together; closing one must not stop the other's updates.
    func testClosingOneViewKeepsTheTimerForTheOther() async throws {
        let service = service(apps: [player], entries: [:])
        service.start()
        service.setViewVisible(true, viewer: .page)
        service.setViewVisible(true, viewer: .menuBarTab)
        service.setViewVisible(false, viewer: .menuBarTab)
        XCTAssertEqual(service.moduleDiagnosticResources["timer"], 1, "closing the panel stopped the open page's updates")
        service.setViewVisible(false, viewer: .menuBarTab)
        service.setViewVisible(false, viewer: .page)
        XCTAssertEqual(service.moduleDiagnosticResources["timer"], 0)
    }

    /// The popover drops its content controller when it closes; the Sound tab's reads must end with it.
    func testTheSoundTabStopsTheTimerWhenThePopoverCloses() async throws {
        let service = service(apps: [player], entries: [:])
        service.start()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: PocketMenuBarView.width, height: 300), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: SoundAppsSection(service: service))
        let opened = try await eventually { service.moduleDiagnosticResources["timer"] == 1 }
        XCTAssertTrue(opened, "the open tab reads the app list")
        // What StatusItemPopoverPresenter.popoverDidClose does.
        window.contentViewController = nil
        let closed = try await eventually { service.moduleDiagnosticResources["timer"] == 0 }
        XCTAssertTrue(closed, "the timer kept running after the popover closed")
        window.close()
    }

    /// Core Audio restarting makes a read fail and drops every tap, so a lowered app plays at full volume again.
    /// The mixer keeps reading until it can put the tap back, even with the page closed.
    func testAFailedReadKeepsRetryingUntilChangedAppsAreTappedAgain() async throws {
        let failing = Mutex(false)
        let defaults = temporaryDefaults()
        var settings = VolumeMixerSettings()
        settings.entries = [player.id: .init(volume: 0.5)]
        settings.save(to: defaults)
        let inventory = MixerInventory(apps: [player], devices: [speakers], defaultUID: speakers.device.uid)
        let service = VolumeMixerService(defaults: defaults, observesHardware: false, readInventory: { _ in
            if failing.withLock({ $0 }) { throw MixerInventory.InventoryError.unavailable }
            return inventory
        }, buildPath: { _, gain, _ in PollingStubPath(gain) })
        addTeardownBlock { @MainActor in service.stopForModule() }
        service.start()
        let active = try await eventually { service.states[self.player.id] == .active }
        XCTAssertTrue(active)

        failing.withLock { $0 = true }
        let failed = try await eventually { service.failure != nil }
        XCTAssertTrue(failed)
        XCTAssertEqual(service.moduleDiagnosticResources["taps"], 0)
        XCTAssertEqual(service.moduleDiagnosticResources["timer"], 1, "a failed read stopped retrying")
        let changed = ChangeFlag()
        withObservationTracking { _ = service.refreshing } onChange: { changed.set() }

        failing.withLock { $0 = false }
        for _ in 0..<300 where service.states[player.id] != .active { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(service.states[player.id], .active, "the lowered app was not tapped again")
        XCTAssertNil(service.failure)
        XCTAssertFalse(changed.value, "retries after a failed read changed the Refresh button")
    }

    /// The every-second read must not flip the Refresh button between enabled and disabled.
    func testBackgroundReadsLeaveTheRefreshStateAlone() async throws {
        let service = service(apps: [player], entries: [:])
        service.start()
        service.setViewVisible(true)
        let loaded = try await eventually { !service.apps.isEmpty && !service.refreshing }
        XCTAssertTrue(loaded)
        _ = try await eventually { !service.refreshing }
        let changed = ChangeFlag()
        withObservationTracking { _ = service.refreshing } onChange: { changed.set() }
        try await Task.sleep(for: .milliseconds(1_600))
        XCTAssertFalse(changed.value, "a polled read changed the Refresh button")
    }

    func testRefreshFromTheButtonShowsItIsReading() async throws {
        let service = service(apps: [player], entries: [:])
        service.start()
        service.setViewVisible(true)
        let loaded = try await eventually { !service.apps.isEmpty && !service.refreshing }
        XCTAssertTrue(loaded)
        service.refresh()
        XCTAssertTrue(service.refreshing)
        let finished = try await eventually { !service.refreshing }
        XCTAssertTrue(finished)
    }

    func testResetAllClearsEveryChangedAppAlsoThoseNotInTheListAndStopsTheTimer() async throws {
        let service = service(apps: [player], entries: [player.id: .init(volume: 0.5), "com.example.quit": .init(muted: true),
                                                         "com.example.neutral": .init()])
        service.start()
        let active = try await eventually { service.states[self.player.id] == .active }
        XCTAssertTrue(active)
        XCTAssertTrue(service.hasChanges)
        XCTAssertEqual(service.unlistedChangeCount, 1, "only the changed app missing from the list counts")
        service.resetAll()
        XCTAssertFalse(service.hasChanges)
        XCTAssertEqual(service.unlistedChangeCount, 0)
        XCTAssertTrue(service.settings.entries.isEmpty)
        let released = try await eventually { service.moduleDiagnosticResources["releasing"] == 0 && service.states[self.player.id] == .native }
        XCTAssertTrue(released)
        XCTAssertEqual(service.moduleDiagnosticResources["timer"], 0)
    }

    func testResetAllHasNothingToDoWhileEveryAppIsUnchanged() {
        XCTAssertFalse(service(apps: [player], entries: [:]).hasChanges)
        XCTAssertFalse(service(apps: [player], entries: [player.id: .init()]).hasChanges, "an app set back by hand is not a change")
    }
}

private final class ChangeFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var changed = false
    var value: Bool { lock.withLock { changed } }
    func set() { lock.withLock { changed = true } }
}
