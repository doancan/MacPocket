import AppKit
import XCTest
@testable import MacPocketCore
@testable import MacPocketApp

/// Records capture requests and lets a test wait for a given number of them without polling.
private actor RecordingCapture: WindowPreviewCapturing {
    private let image: CGImage
    private(set) var requests: [String] = []
    private var waiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    init() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        image = try XCTUnwrap(context.makeImage())
    }

    func image(for window: SwitchableWindow, maxPixels: CGSize) async throws -> WindowImage {
        requests.append(window.id)
        let ready = waiters.filter { requests.count >= $0.count }
        waiters.removeAll { requests.count >= $0.count }
        ready.forEach { $0.continuation.resume() }
        // Long before any session in the test, so a reopened session always counts it as an earlier image.
        return WindowImage(cgImage: image, capturedAt: .distantPast)
    }

    func waitForRequests(_ count: Int) async {
        guard requests.count < count else { return }
        await withCheckedContinuation { waiters.append((count, $0)) }
    }

    func forgetRequests() { requests = [] }
}

@MainActor
final class WindowSwitcherThumbnailReuseTests: XCTestCase {
    private let size = CGSize(width: 480, height: 300)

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
        let capture = try RecordingCapture()
        let model = WindowSwitcherModel(windows: (0..<3).map(window), previews: capture, permitsCapture: { true })
        model.clearThumbnails()
        show(["w0", "w1"], in: model)
        var worker = Task { await model.runThumbnails(maxPixels: size, live: false) }
        for id in ["w0", "w1"] { await waitUntil(model.thumbnailSlot(for: id)) { $0.image != nil } }
        model.clearThumbnails()
        await worker.value

        await capture.forgetRequests()
        show(["w0", "w1", "w2"], in: model)
        worker = Task { await model.runThumbnails(maxPixels: size, live: false) }
        await capture.waitForRequests(3)
        let requests = await capture.requests
        XCTAssertEqual(requests.first, "w2", "the card without an image comes first")
        XCTAssertEqual(Set(requests), ["w0", "w1", "w2"], "cached cards are refreshed once in a snapshot session")
        model.clearThumbnails()
        await worker.value
    }
}
