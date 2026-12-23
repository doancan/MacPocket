import AppKit
import XCTest
@testable import MacPocketCore
@testable import MacPocketWindowSwitcher

/// Records capture requests and lets a test wait for a given number of them without polling.
private actor RecordingCapture: WindowPreviewCapturing {
    private let image: CGImage
    private(set) var requests: [String] = []
    private var failing = Set<String>()
    private var waiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []
    private var imagesPredateTheSession: Bool

    /// `imagesPredateTheSession` stamps images long before any session, so the next snapshot session refreshes them,
    /// until `useRealCaptureTimes` is called; otherwise images carry their real capture time.
    init(imagesPredateTheSession: Bool = false) throws {
        self.imagesPredateTheSession = imagesPredateTheSession
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        image = try XCTUnwrap(context.makeImage())
    }

    func image(for window: SwitchableWindow, maxPixels: CGSize) async throws -> WindowImage {
        requests.append(window.id)
        let ready = waiters.filter { requests.count >= $0.count }
        waiters.removeAll { requests.count >= $0.count }
        ready.forEach { $0.continuation.resume() }
        if failing.contains(window.id) { throw WindowPreviewError.unavailable }
        return WindowImage(cgImage: image, capturedAt: imagesPredateTheSession ? .distantPast : Date())
    }

    func waitForRequests(_ count: Int) async {
        guard requests.count < count else { return }
        await withCheckedContinuation { waiters.append((count, $0)) }
    }

    func forgetRequests() { requests = [] }
    func useRealCaptureTimes() { imagesPredateTheSession = false }
    func fail(_ id: String) { failing.insert(id) }
}

@MainActor
final class WindowSwitcherThumbnailCacheTests: XCTestCase {
    private let size = CGSize(width: 480, height: 300)
    private var clock = ContinuousClock.now

    private func window(_ index: Int) -> SwitchableWindow {
        .init(id: "w\(index)", processID: 1, application: "Fixture", title: "Document \(index)", applicationURL: nil,
              minimized: false, hidden: false, fullScreen: false, frontmost: false, windowAccessible: false,
              canClose: false, canMinimize: false, canFullScreen: false, launchedAt: nil, lastFocusedAt: nil,
              windowID: UInt32(index + 1), frame: CGRect(x: 0, y: 0, width: 800, height: 600))
    }

    private func show(_ ids: [String], in model: WindowSwitcherModel) {
        for id in ids { model.thumbnailVisibilityChanged(id, visible: true, sessionID: model.thumbnailSessionID) }
    }

    /// Waits until `condition` holds for the card, woken by the card's own change notifications instead of a clock.
    private func waitUntil(_ slot: SwitcherThumbnailSlot, _ condition: @escaping (SwitcherThumbnailSlot) -> Bool) async {
        while !condition(slot) {
            await withCheckedContinuation { continuation in
                withObservationTracking { _ = condition(slot) } onChange: { continuation.resume() }
            }
        }
    }

    func testReopeningCapturesANewCardBeforeRefreshingCachedOnes() async throws {
        let capture = try RecordingCapture(imagesPredateTheSession: true)
        let model = WindowSwitcherModel(resumeFrozen: { _ in }, windows: (0..<3).map(window), previews: capture, permitsCapture: { true })
        model.clearThumbnails()
        show(["w0", "w1"], in: model)
        var worker = Task { await model.runThumbnails(maxPixels: size, live: false) }
        for id in ["w0", "w1"] { await waitUntil(model.thumbnailSlot(for: id)) { $0.image != nil } }
        model.clearThumbnails()
        await worker.value

        await capture.forgetRequests()
        // An image taken in this session is not older than it, or the new card would be due again.
        await capture.useRealCaptureTimes()
        show(["w0", "w1", "w2"], in: model)
        worker = Task { await model.runThumbnails(maxPixels: size, live: false) }
        await capture.waitForRequests(3)
        let requests = await capture.requests
        XCTAssertEqual(requests.first, "w2", "the card without an image comes first")
        XCTAssertEqual(requests.sorted(), ["w0", "w1", "w2"], "cached cards are refreshed once in a snapshot session")
        model.clearThumbnails()
        await worker.value
    }

    func testAFailedCaptureWaitsBeforeItIsTriedAgain() async throws {
        let capture = try RecordingCapture()
        await capture.fail("w0")
        let model = WindowSwitcherModel(resumeFrozen: { _ in }, windows: [window(0), window(1)], previews: capture, permitsCapture: { true },
                                        now: { [unowned self] in clock })
        model.clearThumbnails()
        // The selected card jumps ahead of every batch whenever it needs a capture, so a pass that captures w1
        // would have asked for w0 first if its wait were over.
        model.selection = "w0"
        show(["w0"], in: model)
        let worker = Task { await model.runThumbnails(maxPixels: size, live: false) }
        await capture.waitForRequests(1)

        clock += .milliseconds(900)
        show(["w1"], in: model)
        await capture.waitForRequests(2)
        var requests = await capture.requests
        XCTAssertEqual(requests, ["w0", "w1"], "inside the delay the failed window is not asked again")

        clock += .milliseconds(100)
        model.requestThumbnails()
        await capture.waitForRequests(3)
        requests = await capture.requests
        XCTAssertEqual(requests, ["w0", "w1", "w0"])
        XCTAssertTrue(model.unavailableThumbnails.contains("w0"))
        model.clearThumbnails()
        await worker.value
    }

    func testReopeningAfterALongGapForgetsEarlierFailures() async throws {
        let capture = try RecordingCapture()
        await capture.fail("w0")
        let model = WindowSwitcherModel(resumeFrozen: { _ in }, windows: [window(0)], previews: capture, permitsCapture: { true },
                                        now: { [unowned self] in clock })
        model.clearThumbnails()
        show(["w0"], in: model)
        var worker = Task { await model.runThumbnails(maxPixels: size, live: false) }
        // Failures at 0 s, 1 s and 3 s; the waits count from each attempt's start, so the next one would be 4 s.
        await capture.waitForRequests(1)
        clock += .seconds(1)
        model.requestThumbnails()
        await capture.waitForRequests(2)
        clock += .seconds(2)
        model.requestThumbnails()
        await capture.waitForRequests(3)
        model.clearThumbnails()
        await worker.value

        clock += WindowThumbnailBackoff.resetGap
        model.clearThumbnails()
        show(["w0"], in: model)
        worker = Task { await model.runThumbnails(maxPixels: size, live: false) }
        await capture.waitForRequests(4)
        // Forgotten failures start over: the wait after this one failure is 1 s, not the 4 s or more it would be
        // after three earlier failures.
        clock += WindowThumbnailBackoff.initialDelay
        model.requestThumbnails()
        await capture.waitForRequests(5)
        model.clearThumbnails()
        await worker.value
    }

    func testAnEnvironmentChangeTriesAFailedWindowAgainAtOnce() async throws {
        let capture = try RecordingCapture()
        await capture.fail("w0")
        let model = WindowSwitcherModel(resumeFrozen: { _ in }, windows: [window(0)], previews: capture, permitsCapture: { true },
                                        now: { [unowned self] in clock })
        model.clearThumbnails()
        show(["w0"], in: model)
        let worker = Task { await model.runThumbnails(maxPixels: size, live: false) }
        await waitUntil(model.thumbnailSlot(for: "w0")) { $0.unavailable }
        model.invalidateSnapshot()
        model.requestThumbnails()
        await capture.waitForRequests(2)
        model.clearThumbnails()
        await worker.value
    }
}
