import AppKit
import XCTest
import MacPocketCore
@testable import MacPocketClipboard
import MacPocketTestSupport

/// Open Link and Copy Text on a history item. The browser is never opened and the clipboard is a private one.
@MainActor final class ClipboardItemActionTests: XCTestCase {
    private struct ReadFailure: LocalizedError { var errorDescription: String? { "damaged" } }

    private var board: NSPasteboard!
    private var opened: [URL] = []
    private var opens = true

    private func service(readText: @escaping @Sendable (CGImage) throws -> String = { _ in "" }) -> ClipboardService {
        let suite = "MacPocket.ClipboardItemAction." + UUID().uuidString
        let defaults = temporaryDefaults()
        var settings = ClipboardSettings()
        settings.enabled = true
        settings.saveToDisk = false
        settings.save(to: defaults)
        board = NSPasteboard(name: .init(suite))
        addTeardownBlock { await MainActor.run { NSPasteboard(name: .init(suite)).releaseGlobally() } }
        let archive = ClipboardArchive(directory: FileManager.default.temporaryDirectory.appendingPathComponent(suite))
        let service = ClipboardService(host: .idle, defaults: defaults, archive: archive, pasteboard: board, readText: readText,
                                       openURL: { [unowned self] in opened.append($0); return opens })
        service.runWithoutSystemHooksForTesting()
        return service
    }

    private func item(_ content: ClipboardContent, secret: Bool = false) -> ClipboardItem {
        let mark = ClipboardItem.SecretMark(secret: ClipboardSecret(kind: .webToken, masked: "ey…"), expiresAt: .distantFuture)
        return ClipboardItem(content: content, copiedAt: Date(), secret: secret ? mark : nil)
    }

    private func link(_ address: String, secret: Bool = false) throws -> ClipboardItem {
        item(.link(try XCTUnwrap(URL(string: address))), secret: secret)
    }

    private func copy(_ text: String) {
        board.clearContents()
        board.setString(text, forType: .string)
    }

    private func copyImage(_ service: ClipboardService) async throws -> ClipboardItem {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 700, pixelsHigh: 20, bitsPerSample: 8, samplesPerPixel: 4,
                                                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        for x in 0..<700 { bitmap.setColor(.red, atX: x, y: 3) }
        board.clearContents()
        board.setData(try XCTUnwrap(bitmap.representation(using: .png, properties: [:])), forType: .png)
        service.poll()
        await service.waitForPendingCaptures()
        return try XCTUnwrap(service.history.items.first)
    }

    // MARK: Open Link

    func testOnlyWebLinksThatAreNotSecretOpen() throws {
        let service = service()
        for address in ["https://example.com/yol?q=1", "http://example.com", "HTTPS://example.com"] {
            let item = try link(address)
            service.openLink(item)
            XCTAssertEqual(opened.last, item.webLink)
            XCTAssertEqual(opened.last?.absoluteString, address)
        }
        opened = []
        for address in ["file:///Applications/Calculator.app", "javascript:alert(1)", "ssh://example.com", "x-apple.systempreferences:", "https:"] {
            XCTAssertNil(try link(address).webLink, address)
            service.openLink(try link(address))
        }
        for item in [try link("https://example.com/?token=abc", secret: true), item(.text("https://example.com")),
                     item(.files([URL(fileURLWithPath: "/tmp/a")]))] {
            XCTAssertNil(item.webLink)
            service.openLink(item)
        }
        XCTAssertEqual(opened, [])
        XCTAssertNil(service.lastError)
    }

    func testALinkThatDoesNotOpenIsSaid() throws {
        let service = service()
        opens = false
        service.openLink(try link("https://example.com/a"))
        XCTAssertNotNil(service.lastError)
    }

    // MARK: Copy Text

    func testCopiesTheTextOfTheOriginalImageAwayFromTheMainThread() async throws {
        let service = service { image in Thread.isMainThread || image.width != 700 ? "wrong" : "  Türkçe metin\n" }
        let image = try await copyImage(service)
        XCTAssertTrue(image.hasReadableImage)
        let outcome = await service.copyText(of: image)
        XCTAssertEqual(outcome, .copied("Türkçe metin"))
        XCTAssertEqual(board.string(forType: .string), "Türkçe metin")
        XCTAssertFalse(service.isReadingText)
        service.poll()
        XCTAssertEqual(service.history.items.first?.content, .text("Türkçe metin"), "the text joins the history like any copy")
    }

    func testAnImageWithoutTextAndAFailedReadLeaveTheClipboardAlone() async throws {
        let empty = service { _ in " \n" }
        let blank = try await copyImage(empty)
        copy("earlier")
        let noText = await empty.copyText(of: blank)
        XCTAssertEqual(noText, .noText)
        XCTAssertEqual(board.string(forType: .string), "earlier")

        let failing = service { _ in throw ReadFailure() }
        let damaged = try await copyImage(failing)
        copy("earlier")
        let failed = await failing.copyText(of: damaged)
        XCTAssertEqual(failed, .failed("damaged"))
        XCTAssertEqual(board.string(forType: .string), "earlier")
        XCTAssertFalse(failing.isReadingText)
    }

    func testAnImageWhoseFileIsGoneIsSaid() async throws {
        let service = service { _ in "text" }
        let reference = ClipboardImageReference(fileName: "gone.png", pixelWidth: 1, pixelHeight: 1, byteCount: 1)
        let image = try await copyImage(service)
        var missing = image
        missing.content = .image(reference)
        let outcome = await service.copyText(of: missing)
        XCTAssertEqual(outcome, .imageMissing)
    }

    func testTextAndSecretsAreNotRead() async throws {
        let service = service { _ in "text" }
        let image = try await copyImage(service)
        for other in [item(.text("not")), item(image.content, secret: true)] {
            XCTAssertFalse(other.hasReadableImage)
            let outcome = await service.copyText(of: other)
            XCTAssertNil(outcome)
        }
    }

    func testASecondRequestWhileReadingIsIgnored() async throws {
        let gate = BlockingGate()
        let service = service { _ in gate.pass(); return "text" }
        let image = try await copyImage(service)
        let first = Task { await service.copyText(of: image) }
        await gate.reached()
        XCTAssertTrue(service.isReadingText)
        let second = await service.copyText(of: image)
        XCTAssertNil(second)
        gate.open()
        let outcome = await first.value
        XCTAssertEqual(outcome, .copied("text"))
    }

    func testTextReadTooLateIsDropped() async throws {
        let changes: [(String, (ClipboardService, ClipboardItem) -> Void)] = [
            ("something else was copied", { _, _ in self.copy("newer") }),
            ("the item was deleted", { $0.remove($1) }),
            ("the module stopped", { service, _ in service.stopForModule() }),
        ]
        for (reason, change) in changes {
            let gate = BlockingGate()
            let service = service { _ in gate.pass(); return "late" }
            let image = try await copyImage(service)
            let reading = Task { await service.copyText(of: image) }
            await gate.reached()
            change(service, image)
            gate.open()
            let outcome = await reading.value
            XCTAssertNil(outcome, reason)
            XCTAssertNotEqual(board.string(forType: .string), "late", reason)
            XCTAssertFalse(service.isReadingText, reason)
        }
    }
}
