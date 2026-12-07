import XCTest
@testable import MacPocketApp
import MacPocketCore
import MacPocketTestSupport

@MainActor private final class BenchmarkDriver: MultitouchDeviceDriving {
    var isAvailable: Bool { true }
    func deviceKeys() -> Set<UInt64> { [1] }
    func startDevices() -> Set<UInt64> { [1] }
    func stopDevices() {}
    func observeHardware(willSleep: @escaping @MainActor () -> Void, changed: @escaping @MainActor (Bool) -> Void) {}
    func stopObservingHardware() {}
}

/// The contact callback's whole per-frame path, as the multitouch thread runs it: decoding the driver's raw touch
/// records, the hub's fan-out, the gesture relay and arbiter, the finger board the click and motion taps read, and
/// (in one configuration) the Window Switcher's recognizer. Every frame is a recorded-style synthetic sequence at
/// 120 Hz. Nothing is posted: the service has no hardware and records its actions.
///
/// By default one pass checks that the gestures still arrive. `MACPOCKET_TRACKPAD_BENCHMARK=1` times many passes
/// and writes `.build/performance/trackpad/benchmark.json`.
@MainActor final class TrackpadHotPathBenchmarkTests: XCTestCase {
    private static let benchmark = ProcessInfo.processInfo.environment["MACPOCKET_TRACKPAD_BENCHMARK"] == "1"
    private static let frameInterval = 1.0 / 120
    /// `-c release` needs `-Xswiftc -DDEBUG` for the test helpers, so `assert` (gone when optimized) tells the builds apart.
    private static let buildConfiguration: String = {
        var optimized = true
        assert({ optimized = false; return true }())
        return optimized ? "optimized" : "unoptimized"
    }()
    /// Size of one record in the driver's touch array, and the offsets the decoder reads.
    private static let recordSize = 96

    private enum Configuration: String, CaseIterable {
        case tapsOnly, allGestures, allGesturesAndSwitcher
    }

    /// One frame as the driver hands it over: a packed array of touch records.
    private struct RawFrame {
        let bytes: [UInt8]
        let count: Int
    }

    private final class Box<Value> {
        var value: Value
        init(_ value: Value) { self.value = value }
    }

    private struct Sequence {
        let name: String
        let frames: [RawFrame]
    }

    func testContactFramesRunTheWholePerFramePath() async throws {
        var rows: [[String: Any]] = []
        for configuration in Configuration.allCases {
            let defaults = temporaryDefaults()
            let recorder = RecordingInputActions(defaults: defaults)
            let hub = TrackpadContactHub()
            let stream = TrackpadContactStream(driver: BenchmarkDriver(), hub: hub)
            let service = TrackpadGestureService(defaults: defaults, stream: stream, executor: recorder, usesHardware: false,
                                                 secondsSinceLeftClick: { .infinity }, frontmostApplication: { "com.example.browser" },
                                                 systemPreferences: { [] }, secureInput: { false })
            service.start()
            apply(configuration, to: &service.settings)
            let switcher = TrackpadSwipeMonitor(stream: stream, relay: TrackpadGestureRelay())
            if configuration == .allGesturesAndSwitcher { switcher.configure(options: .init(fingers: 3)) { _ in } }
            XCTAssertTrue(service.listening)

            var clock = 1.0
            let sequences = Self.sequences()
            if Self.benchmark {
                let arbiterConfiguration = try XCTUnwrap(service.settings.arbiterConfiguration())
                for sequence in sequences {
                    // The whole path, then its two largest parts alone, so each change can be told apart.
                    let parts: [(String, (RawFrame, Double) -> Void)] = [
                        ("path", { frame, time in self.deliver(frame, hub: hub, at: time) }),
                        ("decoder", { frame, _ in Self.decode(frame) }),
                        ("arbiter", { [arbiter = Box(TrackpadGestureArbiter(configuration: arbiterConfiguration))] frame, time in
                            let contacts = Self.decode(frame)
                            _ = arbiter.value.process(device: 1, contacts: contacts, timestamp: time)
                            _ = arbiter.value.claim(device: 1)
                        }),
                    ]
                    for (part, run) in parts {
                        let nanoseconds = measure(sequence, clock: &clock, run: run)
                        rows.append(["configuration": configuration.rawValue, "sequence": sequence.name, "part": part,
                                     "framesPerPass": sequence.frames.count,
                                     "medianNanosecondsPerFrame": nanoseconds.median, "minimumNanosecondsPerFrame": nanoseconds.minimum])
                        print("trackpad-benchmark \(configuration.rawValue) \(sequence.name) \(part): median \(Int(nanoseconds.median)) ns/frame, "
                              + "min \(Int(nanoseconds.minimum)) ns/frame")
                    }
                }
            } else {
                for sequence in sequences { feed(sequence, hub: hub, clock: &clock) }
                let expected = configuration == .tapsOnly ? 1 : 4
                for _ in 0..<100 where recorder.performed.count < expected { try await Task.sleep(for: .milliseconds(10)) }
                let actions = Set(recorder.performed.map(\.action))
                if configuration == .tapsOnly {
                    XCTAssertEqual(recorder.performed.map(\.action), [.middleClick], "only the tap acts; the motions are scrolls to it")
                } else {
                    XCTAssertEqual(actions, [.middleClick, .previousTab, .newTab, .rightSidebar], "a tap, a rotation, a pinch and a swipe")
                }
            }
            switcher.stop()
            service.stopForModule()
            XCTAssertEqual(stream.subscriberCount, 0)
        }
        if Self.benchmark {
            let destination = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build/performance/trackpad")
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            let report: [String: Any] = ["measurements": rows, "frameRateHz": 120, "build": Self.buildConfiguration,
                                         "boundary": "TrackpadContactDecoder.decode + TrackpadContactHub.deliver, as the multitouch callback runs them"]
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                .write(to: destination.appendingPathComponent("benchmark.json"))
        }
    }

    private func apply(_ configuration: Configuration, to settings: inout TrackpadGestureSettings) {
        settings.enabled = true
        guard configuration != .tapsOnly else { return }
        let actions: [TrackpadGesture: MouseButtonAction] = [
            .threeFingerTap: .middleClick, .fourFingerTap: .missionControl, .threeFingerClick: .middleClick,
            .rotateClockwise: .nextTab, .rotateCounterClockwise: .previousTab, .pinchClose: .closeTab, .pinchOpen: .newTab,
            .swipeLeft: .leftSidebar, .swipeRight: .rightSidebar,
        ]
        for (gesture, action) in actions { settings.set(.init(action), for: gesture, application: nil) }
        settings.blockSystemZoom = true
        settings.blockSystemSpacesSwipe = true
    }

    // MARK: - Feeding

    /// What the multitouch callback does with one frame.
    private func deliver(_ frame: RawFrame, hub: TrackpadContactHub, at timestamp: Double) {
        frame.bytes.withUnsafeBytes { buffer in
            hub.deliver(device: 1, contacts: TrackpadContactDecoder.decode(touches: buffer.baseAddress, count: frame.count), timestamp: timestamp)
        }
    }

    @discardableResult private static func decode(_ frame: RawFrame) -> [SwitcherGestureContact]? {
        frame.bytes.withUnsafeBytes { buffer in TrackpadContactDecoder.decode(touches: buffer.baseAddress, count: frame.count) }
    }

    private func feed(_ sequence: Sequence, hub: TrackpadContactHub, clock: inout Double) {
        feed(sequence, clock: &clock) { frame, time in deliver(frame, hub: hub, at: time) }
    }

    private func feed(_ sequence: Sequence, clock: inout Double, run: (RawFrame, Double) -> Void) {
        for frame in sequence.frames {
            run(frame, clock)
            clock += Self.frameInterval
        }
        // Fingers rest off the trackpad before the next touch.
        clock += 0.3
    }

    /// Nanoseconds per frame over several rounds, each feeding the sequence many times after a warm-up.
    private func measure(_ sequence: Sequence, clock: inout Double, run: (RawFrame, Double) -> Void) -> (median: Double, minimum: Double) {
        let rounds = 9, passes = 400
        for _ in 0..<50 { feed(sequence, clock: &clock, run: run) }
        var samples: [Double] = []
        for _ in 0..<rounds {
            let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            for _ in 0..<passes { feed(sequence, clock: &clock, run: run) }
            let elapsed = Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start)
            samples.append(elapsed / Double(passes * sequence.frames.count))
        }
        samples.sort()
        return (samples[samples.count / 2], samples[0])
    }

    // MARK: - Sequences

    /// Each touch starts and ends with all fingers up, as the driver reports it.
    private static func sequences() -> [Sequence] {
        let aspect = TrackpadGestureArbiter.Configuration.defaultAspect
        // Three fingers resting for 0.1 s.
        let tap = (0..<12).map { _ in [(0.40, 0.5), (0.50, 0.52), (0.60, 0.5)] }
        // Two parallel fingers scrolling up 0.3 of the height.
        let scroll = (0..<60).map { step in
            let y = 0.3 + Double(step) * 0.005
            return [(0.45, y), (0.55, y)]
        }
        // Two fingers turning 2° a frame around the middle, 120° in all.
        let rotation = (0..<60).map { step in
            let angle = Double(step) * 2 * .pi / 180
            return [(0.5 + 0.2 * cos(angle) / aspect, 0.5 + 0.2 * sin(angle)), (0.5 - 0.2 * cos(angle) / aspect, 0.5 - 0.2 * sin(angle))]
        }
        // Two fingers spreading apart from 0.1 to 0.3 of the height.
        let pinch = (0..<40).map { step in
            let half = (0.1 + Double(step) * 0.005) / 2 / aspect
            return [(0.5 - half, 0.5), (0.5 + half, 0.5)]
        }
        // Four fingers moving right together, about 0.3 of the width.
        let swipe = (0..<50).map { step in
            let shift = Double(step) * 0.006
            return [(0.25 + shift, 0.45), (0.32 + shift, 0.55), (0.39 + shift, 0.56), (0.46 + shift, 0.47)]
        }
        return [("threeFingerTap", tap), ("twoFingerScroll", scroll), ("twoFingerRotation", rotation),
                ("twoFingerPinch", pinch), ("fourFingerSwipe", swipe)].map { name, frames in
            Sequence(name: name, frames: [frame([])] + frames.map(frame) + [frame([])])
        }
    }

    /// Touch records with the path identity at 16, the touching state (4) at 20 and the position at 32 and 36.
    private static func frame(_ points: [(Double, Double)]) -> RawFrame {
        var bytes = [UInt8](repeating: 0, count: max(points.count, 1) * recordSize)
        bytes.withUnsafeMutableBytes { buffer in
            for (index, point) in points.enumerated() {
                let base = index * recordSize
                buffer.storeBytes(of: Int32(index + 1), toByteOffset: base + 16, as: Int32.self)
                buffer.storeBytes(of: Int32(4), toByteOffset: base + 20, as: Int32.self)
                buffer.storeBytes(of: Float(point.0), toByteOffset: base + 32, as: Float.self)
                buffer.storeBytes(of: Float(point.1), toByteOffset: base + 36, as: Float.self)
            }
        }
        return RawFrame(bytes: bytes, count: points.count)
    }
}
