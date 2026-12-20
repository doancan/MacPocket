import AppKit
import XCTest
import MacPocketCore
@testable import MacPocketClipboard
import MacPocketTestSupport

@MainActor final class ClipboardImageCaptureTests: XCTestCase {
    private func fixture(saveToDisk: Bool = false, clearAfterMinutes: Int? = nil) -> (ClipboardService, NSPasteboard, ClipboardArchive) {
        let suite = "MacPocket.ClipboardImageCapture." + UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let archive = ClipboardArchive(directory: directory)
        let defaults = temporaryDefaults()
        var settings = ClipboardSettings()
        settings.enabled = true
        settings.saveToDisk = saveToDisk
        settings.retentionDays = nil
        settings.clearClipboardAfterMinutes = clearAfterMinutes
        settings.save(to: defaults)
        let board = NSPasteboard(name: .init(suite))
        addTeardownBlock {
            await MainActor.run { NSPasteboard(name: .init(suite)).releaseGlobally() }
            try? FileManager.default.removeItem(at: directory)
        }
        let service = ClipboardService(host: .idle, defaults: defaults, archive: archive, pasteboard: board)
        service.runWithoutSystemHooksForTesting()
        return (service, board, archive)
    }

    private func bitmap(width: Int, height: Int) throws -> NSBitmapImageRep {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                                 bytesPerRow: 0, bitsPerPixel: 0))
        for x in 0..<width { for y in 0..<height { rep.setColor(NSColor(red: CGFloat(x % 7) / 7, green: 0.4, blue: CGFloat(y % 5) / 5, alpha: 1), atX: x, y: y) } }
        return rep
    }

    private func put(_ data: Data, as type: NSPasteboard.PasteboardType, on board: NSPasteboard) {
        board.clearContents()
        board.setData(data, forType: type)
    }

    private func put(_ text: String, on board: NSPasteboard) {
        board.clearContents()
        board.setString(text, forType: .string)
    }

    private func imageReference(_ item: ClipboardItem?) -> ClipboardImageReference? {
        if case let .image(reference) = item?.content { reference } else { nil }
    }

    /// The image is decoded and stored off the main thread: `poll()` returns before it is in the history.
    func testImageIsRecordedAfterPollReturns() async throws {
        let (service, board, _) = fixture()
        let png = try XCTUnwrap(bitmap(width: 40, height: 30).representation(using: .png, properties: [:]))
        put(png, as: .png, on: board)

        service.poll()
        XCTAssertTrue(service.history.items.isEmpty, "Decoding must not happen inside the poll")
        await service.waitForPendingCaptures()

        let reference = try XCTUnwrap(imageReference(service.history.items.first))
        XCTAssertEqual(reference.pixelWidth, 40)
        XCTAssertEqual(reference.pixelHeight, 30)
        XCTAssertNotNil(service.image(for: reference))
    }

    /// The panel's full preview gets the image at the panel's size, not the full screenshot.
    func testPreviewImageIsDownscaledToThePanelSize() async throws {
        let (service, board, _) = fixture()
        let blank = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 3_000, pixelsHigh: 2_000, bitsPerSample: 8,
                                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                                   bytesPerRow: 0, bitsPerPixel: 0))
        put(try XCTUnwrap(blank.representation(using: .png, properties: [:])), as: .png, on: board)
        service.poll()
        await service.waitForPendingCaptures()

        let reference = try XCTUnwrap(imageReference(service.history.items.first))
        let loaded = await service.previewImage(for: reference)
        let preview = try XCTUnwrap(loaded)
        let pixels = try XCTUnwrap(preview.representations.first)
        XCTAssertEqual(max(pixels.pixelsWide, pixels.pixelsHigh), ClipboardService.previewPixelSize)
        XCTAssertLessThan(ClipboardService.previewPixelSize, 3_000)
    }

    /// The clear timer an image starts empties the clipboard while it still holds that image.
    func testClearAfterAnImageEmptiesTheClipboardWhileItHoldsTheImage() async throws {
        let (service, board, _) = fixture(clearAfterMinutes: 1)
        let png = try XCTUnwrap(bitmap(width: 20, height: 20).representation(using: .png, properties: [:]))
        put(png, as: .png, on: board)
        service.poll()
        await service.waitForPendingCaptures()
        XCTAssertNotNil(imageReference(service.history.items.first))

        service.clearExpiredClipboard()

        XCTAssertNil(board.data(forType: .png))
    }

    /// A password copied while an image is still being prepared is not in the history, so the clear timer the image
    /// starts must not empty the clipboard of it.
    func testClearAfterAnImageLeavesALaterCopyTheHistoryIgnored() async throws {
        let (service, board, _) = fixture(clearAfterMinutes: 1)
        let png = try XCTUnwrap(bitmap(width: 20, height: 20).representation(using: .png, properties: [:]))
        put(png, as: .png, on: board)
        service.poll()
        board.clearContents()
        board.setString("hunter2", forType: .string)
        board.setString("", forType: .init("org.nspasteboard.ConcealedType"))
        service.poll()
        await service.waitForPendingCaptures()
        XCTAssertNotNil(imageReference(service.history.items.first), "the image was kept")

        service.clearExpiredClipboard()

        XCTAssertEqual(board.string(forType: .string), "hunter2")
    }

    /// Text copied while an image is still being prepared lands above it, in the order the copies were made.
    func testTextCopiedAfterAnImageStaysNewer() async throws {
        let (service, board, _) = fixture()
        let png = try XCTUnwrap(bitmap(width: 20, height: 20).representation(using: .png, properties: [:]))
        put(png, as: .png, on: board)
        service.poll()
        put("after the image", on: board)
        service.poll()
        await service.waitForPendingCaptures()

        XCTAssertEqual(service.history.items.count, 2)
        XCTAssertEqual(service.history.items.first?.content, .text("after the image"))
        XCTAssertNotNil(imageReference(service.history.items.last))
        XCTAssertGreaterThan(try XCTUnwrap(service.history.items.first?.copiedAt), try XCTUnwrap(service.history.items.last?.copiedAt))
    }

    func testTIFFImageIsStoredAsPNG() async throws {
        let (service, board, archive) = fixture(saveToDisk: true)
        let tiff = try XCTUnwrap(bitmap(width: 12, height: 9).tiffRepresentation)
        put(tiff, as: .tiff, on: board)
        service.poll()
        await service.waitForPendingCaptures()

        let reference = try XCTUnwrap(imageReference(service.history.items.first))
        XCTAssertEqual(reference.pixelWidth, 12)
        let stored = try Data(contentsOf: archive.imageURL(reference.fileName))
        XCTAssertEqual(stored.prefix(4), Data([0x89, 0x50, 0x4E, 0x47]))
    }

    /// Erasing everything while an image is still being prepared must not bring it back or leave its file.
    func testEraseWhileAnImageIsPreparedLeavesNothing() async throws {
        let (service, board, archive) = fixture(saveToDisk: true)
        let png = try XCTUnwrap(bitmap(width: 16, height: 16).representation(using: .png, properties: [:]))
        put(png, as: .png, on: board)
        service.poll()
        service.eraseEverything()
        await service.waitForPendingCaptures()

        XCTAssertTrue(service.history.items.isEmpty)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: archive.imagesDirectory.path)) ?? []
        XCTAssertEqual(files, [])
    }
}
