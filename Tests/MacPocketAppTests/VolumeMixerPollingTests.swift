import CoreAudio
import MacPocketCore
import Observation
import XCTest
@testable import MacPocketApp

private final class PollingStubPath: MixerAudioPath, Sendable {
    let gain: AudioRenderGain
    var needsRebuild: Bool { false }
    var progress: (capture: UInt64, output: UInt64)? { (1, 1) }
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

    func testThePageKeepsTheTimerUntilItCloses() async throws {
        let service = service(apps: [player], entries: [:])
        service.start()
        service.setViewVisible(true)
        XCTAssertEqual(service.moduleDiagnosticResources["timer"], 1)
        service.setViewVisible(false)
        XCTAssertEqual(service.moduleDiagnosticResources["timer"], 0)
    }

    /// The every-second read must not flip the Refresh button between enabled and disabled.
    func testBackgroundReadsLeaveTheRefreshStateAlone() async throws {
        let service = service(apps: [player], entries: [:])
        service.start()
        let loaded = try await eventually { !service.apps.isEmpty && !service.refreshing }
        XCTAssertTrue(loaded)
        service.setViewVisible(true)
        _ = try await eventually { !service.refreshing }
        let changed = ChangeFlag()
        withObservationTracking { _ = service.refreshing } onChange: { changed.set() }
        try await Task.sleep(for: .milliseconds(1_600))
        XCTAssertFalse(changed.value, "a polled read changed the Refresh button")
    }

    func testRefreshFromTheButtonShowsItIsReading() async throws {
        let service = service(apps: [player], entries: [:])
        service.start()
        let loaded = try await eventually { !service.apps.isEmpty && !service.refreshing }
        XCTAssertTrue(loaded)
        service.refresh()
        XCTAssertTrue(service.refreshing)
        let finished = try await eventually { !service.refreshing }
        XCTAssertTrue(finished)
    }
}

private final class ChangeFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var changed = false
    var value: Bool { lock.withLock { changed } }
    func set() { lock.withLock { changed = true } }
}
