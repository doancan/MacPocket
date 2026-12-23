import AppKit
import XCTest
@testable import MacPocketCore
@testable import MacPocketScreenshot
import MacPocketTestSupport

/// "Copy Text" on the preview card and in the editor: what reaches the clipboard and what the person is told.
@MainActor
final class ScreenshotTextCopyTests: XCTestCase {
    private struct ReadFailure: Error {}

    private var pasteboard: NSPasteboard!
    private var notices: [String] = []

    override func setUp() async throws {
        pasteboard = NSPasteboard.withUniqueName()
        pasteboard.setString("earlier", forType: .string)
        notices = []
    }

    override func tearDown() async throws {
        pasteboard.releaseGlobally()
        pasteboard = nil
    }

    func testCardCopiesTheTextAndStaysOpen() async throws {
        let model = QuickAccessModel(capture: capture(try image()), service: service(), textCopier: copier { _ in "  MacPocket 2026\n" })
        var closed = false
        model.close = { closed = true }

        model.copyText()
        XCTAssertTrue(model.working)
        await model.outputTask?.value

        XCTAssertEqual(pasteboard.string(forType: .string), "MacPocket 2026")
        XCTAssertEqual(notices, ["text.viewfinder"])
        XCTAssertFalse(model.working)
        XCTAssertFalse(closed, "the picture is not on the clipboard, so the card stays")
    }

    func testNoTextIsSaidAndLeavesTheClipboardAlone() async throws {
        let model = QuickAccessModel(capture: capture(try image()), service: service(), textCopier: copier { _ in " \n" })
        model.copyText()
        await model.outputTask?.value
        XCTAssertEqual(pasteboard.string(forType: .string), "earlier")
        XCTAssertEqual(notices, ["questionmark.circle"])
    }

    func testAFailedReadIsSaidAndLeavesTheClipboardAlone() async throws {
        let model = editor(try image(), copier { _ in throw ReadFailure() })
        model.copyText()
        await model.outputTask?.value
        XCTAssertEqual(pasteboard.string(forType: .string), "earlier")
        XCTAssertEqual(notices, ["exclamationmark.triangle"])
        XCTAssertFalse(model.outputBusy)
    }

    func testClosingTheEditorWhileReadingCopiesNothing() async throws {
        let gate = BlockingGate()
        let model = editor(try image(), copier { _ in gate.pass(); return "late" })
        model.copyText()
        let reading = model.outputTask
        await gate.reached()
        model.cancelOutput()
        gate.open()
        await reading?.value
        XCTAssertEqual(pasteboard.string(forType: .string), "earlier")
        XCTAssertEqual(notices, [])
    }

    /// Leaving the card with the pointer must not close it before the text is read and reported.
    func testTheCardStaysOpenUntilTheTextIsRead() async throws {
        let gate = BlockingGate()
        let model = QuickAccessModel(capture: capture(try image()), service: service(), textCopier: copier { _ in gate.pass(); return "text" })
        var staysOpen: [Bool] = []
        model.staysOpenChanged = { staysOpen.append($0) }
        model.hovering = true
        model.copyText()
        let reading = model.outputTask
        await gate.reached()
        model.hovering = false
        XCTAssertEqual(staysOpen, [true, true, true])
        gate.open()
        await reading?.value
        XCTAssertEqual(staysOpen.last, false)
        XCTAssertEqual(notices, ["text.viewfinder"])
    }

    /// The canvas already dims what a drawn crop cuts away, so its text must not be copied.
    func testADrawnCropIsAppliedBeforeReading() async throws {
        let model = editor(try image(), copier { "\($0.width) × \($0.height)" })
        model.selectCrop(from: .zero, to: CGPoint(x: 30, y: 20))
        model.copyText()
        await model.outputTask?.value
        XCTAssertEqual(pasteboard.string(forType: .string), "30 × 20")
        XCTAssertTrue(model.canUndo)
    }

    func testReadsAwayFromTheMainThread() async throws {
        let outcome = try await copier { _ in Thread.isMainThread ? "main" : "background" }.copy(from: try image())
        XCTAssertEqual(outcome, .copied("background"))
    }

    /// Text the person pixelated must not reach the clipboard, so the reader gets the picture as it is shown.
    func testEditorReadsThePictureAsShown() async throws {
        let model = editor(try image(), copier { image in
            let shown = image.dataProvider?.data as Data?
            return shown?.first == 255 ? "original" : "\(image.width) wide, edited"
        })
        model.add(.highlight(CGRect(x: 0, y: 0, width: 90, height: 40), color: .black))
        model.copyText()
        await model.outputTask?.value
        XCTAssertEqual(pasteboard.string(forType: .string), "90 wide, edited")
    }

    // MARK: Fixtures

    private func service() -> ScreenshotService {
        testScreenshotService { [weak self] _, symbol in self?.notices.append(symbol) }
    }

    private func editor(_ image: CGImage, _ copier: ScreenshotTextCopier) -> ScreenshotEditorModel {
        ScreenshotEditorModel(capture: capture(image), service: service(), textCopier: copier) { _ in }
    }

    private func copier(_ read: @escaping @Sendable (CGImage) throws -> String) -> ScreenshotTextCopier {
        ScreenshotTextCopier(read: read, pasteboard: pasteboard)
    }

    private func capture(_ image: CGImage) -> ScreenshotCapture {
        ScreenshotCapture(image: image, scale: 1, fileURL: nil, date: Date(timeIntervalSince1970: 100), mode: .area)
    }

    /// A plain white picture.
    private func image() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 90, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 90, height: 40))
        return try XCTUnwrap(context.makeImage())
    }
}
