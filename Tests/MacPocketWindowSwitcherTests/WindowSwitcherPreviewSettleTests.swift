import AppKit
import XCTest
@testable import MacPocketCore
@testable import MacPocketWindowSwitcher

private actor RecordingCapture: WindowPreviewCapturing {
    private let image: WindowImage
    private(set) var requests: [String] = []

    init() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        image = WindowImage(cgImage: try XCTUnwrap(context.makeImage()))
    }

    func image(for window: SwitchableWindow, maxPixels: CGSize) async throws -> WindowImage {
        requests.append(window.id)
        return image
    }
}

/// Sleeps until the test wakes it, so the settle interval never depends on the clock.
@MainActor
private final class ManualSleeper {
    private(set) var requested: [Duration] = []
    private var waiting: [CheckedContinuation<Void, Never>] = []
    var waitingCount: Int { waiting.count }

    func sleep(_ duration: Duration) async {
        requested.append(duration)
        await withCheckedContinuation { waiting.append($0) }
    }

    func wakeAll() {
        let sleepers = waiting
        waiting = []
        sleepers.forEach { $0.resume() }
    }
}

@MainActor
final class WindowSwitcherPreviewSettleTests: XCTestCase {
    private let size = CGSize(width: 800, height: 600)
    private var clock = ContinuousClock.now
    private var sleeper: ManualSleeper!
    private var capture: RecordingCapture!
    private var model: WindowSwitcherModel!

    override func setUp() async throws {
        sleeper = ManualSleeper()
        capture = try RecordingCapture()
        model = WindowSwitcherModel(resumeFrozen: { _ in }, windows: (0..<3).map(window), previews: capture, permitsCapture: { true },
                                    now: { [unowned self] in clock }, sleep: { [sleeper] in await sleeper?.sleep($0) })
    }

    override func tearDown() async throws { sleeper.wakeAll() }

    private func window(_ index: Int) -> SwitchableWindow {
        .init(id: "w\(index)", processID: 1, application: "Fixture", title: "Document \(index)", applicationURL: nil,
              minimized: false, hidden: false, fullScreen: false, frontmost: false, windowAccessible: false,
              canClose: false, canMinimize: false, canFullScreen: false, launchedAt: nil, lastFocusedAt: nil,
              windowID: UInt32(index + 1))
    }

    private func step(to id: String, after milliseconds: Int) {
        clock = clock.advanced(by: .milliseconds(milliseconds))
        model.selection = id
    }

    /// Lets started requests reach their sleep; the main actor runs them in order, so no time passes.
    private func untilSleeping(_ count: Int) async {
        for _ in 0..<100 where sleeper.waitingCount < count { await Task.yield() }
        XCTAssertEqual(sleeper.waitingCount, count)
    }

    func testASingleStepCapturesAtOnce() async {
        model.selection = "w0"
        await model.loadSelectedPreview(maxPixels: size)
        let requests = await capture.requests
        XCTAssertEqual(requests, ["w0"])
        XCTAssertEqual(sleeper.requested, [])
        XCTAssertEqual(model.selectedPreview?.id, "w0")
    }

    func testABurstCapturesOnlyWhereTheSelectionSettles() async {
        model.selection = "w0"
        await model.loadSelectedPreview(maxPixels: size)
        step(to: "w1", after: 40)
        let passed = Task { await model.loadSelectedPreview(maxPixels: size) }
        await untilSleeping(1)
        step(to: "w2", after: 40)
        passed.cancel()
        let settled = Task { await model.loadSelectedPreview(maxPixels: size) }
        await untilSleeping(2)
        sleeper.wakeAll()
        await passed.value
        await settled.value
        let requests = await capture.requests
        XCTAssertEqual(requests, ["w0", "w2"])
        XCTAssertEqual(sleeper.requested, [WindowSwitcherModel.previewSettleInterval, WindowSwitcherModel.previewSettleInterval])
        XCTAssertEqual(model.selectedPreview?.id, "w2")
    }

    func testAStepAfterTheSelectionSettledCapturesAtOnce() async {
        model.selection = "w0"
        await model.loadSelectedPreview(maxPixels: size)
        step(to: "w1", after: 200)
        await model.loadSelectedPreview(maxPixels: size)
        let requests = await capture.requests
        XCTAssertEqual(requests, ["w0", "w1"])
        XCTAssertEqual(sleeper.requested, [])
    }

    func testANewSessionCapturesItsFirstPreviewAtOnce() async {
        model.selection = "w0"
        await model.loadSelectedPreview(maxPixels: size)
        model.clearThumbnails()
        step(to: "w1", after: 10)
        await model.loadSelectedPreview(maxPixels: size)
        let requests = await capture.requests
        XCTAssertEqual(requests, ["w0", "w1"])
        XCTAssertEqual(sleeper.requested, [])
    }
}
