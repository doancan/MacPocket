import AppKit
import os
import XCTest
import MacPocketCore
@testable import MacPocketClipboard
import MacPocketTestSupport

@MainActor final class ClipboardPersistenceTests: XCTestCase {
    /// The fixture's private pasteboard, for tests that copy something.
    private var pasteboard: NSPasteboard?

    private var defaults: UserDefaults?

    private func fixture(history: ClipboardHistory = ClipboardHistory(),
                         onWrite: (@Sendable (ClipboardHistory) throws -> Void)? = nil,
                         read: (@Sendable (ClipboardArchive) throws -> ClipboardHistory)? = nil) throws -> (ClipboardService, ClipboardArchive) {
        let suite = "MacPocket.ClipboardPersistence." + UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let archive = ClipboardArchive(directory: directory)
        try archive.save(history)
        let defaults = temporaryDefaults()
        self.defaults = defaults
        var settings = ClipboardSettings()
        settings.enabled = true
        settings.save(to: defaults)
        let pasteboard = NSPasteboard(name: .init(suite))
        addTeardownBlock {
            await MainActor.run { NSPasteboard(name: .init(suite)).releaseGlobally() }
            try? FileManager.default.removeItem(at: directory)
        }
        self.pasteboard = pasteboard
        let writer = (onWrite == nil && read == nil) ? nil : ClipboardArchiveWriter(
            archive: archive,
            read: { try read?(archive) ?? archive.load() },
            write: { history in try onWrite?(history); try archive.save(history) })
        return (ClipboardService(host: .idle, defaults: defaults, archive: archive, pasteboard: pasteboard, archiveWriter: writer,
                                 pasteAccess: { .allowed }), archive)
    }

    private func copyText(_ text: String, into service: ClipboardService) throws {
        let board = try XCTUnwrap(pasteboard)
        board.clearContents()
        board.setString(text, forType: .string)
        service.poll()
    }

    private func item(_ content: ClipboardContent = .text("fixture"), pinned: Bool = false) -> ClipboardItem {
        ClipboardItem(content: content, copiedAt: Date(timeIntervalSince1970: 1_800_000_000), pinned: pinned)
    }

    /// Writes the stored settings as Settings › Import does; the service follows them.
    private func importSettings(saveToDisk: Bool, into service: ClipboardService) throws {
        var imported = service.settings
        imported.saveToDisk = saveToDisk
        imported.save(to: try XCTUnwrap(defaults))
        XCTAssertEqual(service.settings.saveToDisk, saveToDisk, "The service follows the import")
    }

    /// Only the person switching the toggle off erases the saved history; an import or reset that does it keeps the file.
    func testImportingSettingsWithDiskStorageOffKeepsTheSavedHistory() throws {
        let history = ClipboardHistory(items: [item(pinned: true)])
        let (service, archive) = try fixture(history: history)
        service.loadStoredHistory()
        try importSettings(saveToDisk: false, into: service)
        XCTAssertEqual(try archive.load(), history)
        XCTAssertEqual(service.history, history, "What is shown stays")
    }

    func testSwitchingTheToggleOffErasesTheSavedHistory() throws {
        let (service, archive) = try fixture(history: ClipboardHistory(items: [item()]))
        service.loadStoredHistory()
        service.setSaveToDisk(false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: archive.directory.path))
    }

    /// With disk storage off nothing is written to the kept file, and turning it on again uses that file instead of
    /// writing the history in memory over it. Copies made meanwhile are put on top of it, not dropped.
    func testTurningDiskStorageBackOnAfterAnImportUsesTheKeptFile() throws {
        let saved = ClipboardHistory(items: [item(.text("saved"), pinned: true)])
        let (service, archive) = try fixture(history: saved)
        service.loadStoredHistory()
        try importSettings(saveToDisk: false, into: service)
        try copyText("copied while off", into: service)
        service.flushSave()
        XCTAssertEqual(try archive.load(), saved, "Nothing is written while disk storage is off")
        XCTAssertEqual(service.history.items.map(\.content), [.text("copied while off"), .text("saved")])
        try importSettings(saveToDisk: true, into: service)
        let expected: [ClipboardContent] = [.text("copied while off"), .text("saved")]
        XCTAssertEqual(service.history.items.map(\.content), expected)
        XCTAssertEqual(try archive.load().items.map(\.content), expected)
        XCTAssertTrue(try archive.load().items[1].pinned)
    }

    /// A copy made while storage was off that the kept file already holds refreshes that item instead of doubling it.
    func testACopyOfAKeptItemMadeWhileOffIsNotDuplicated() throws {
        let (service, archive) = try fixture(history: ClipboardHistory(items: [item(.text("again")), item(.text("older"))]))
        service.loadStoredHistory()
        try importSettings(saveToDisk: false, into: service)
        try copyText("again", into: service)
        try importSettings(saveToDisk: true, into: service)
        XCTAssertEqual(try archive.load().items.map(\.content), [.text("again"), .text("older")])
    }

    /// Clearing the unpinned items keeps the pinned ones in the kept file, as it does with disk storage on.
    func testClearingUnpinnedItemsWhileTheFileIsKeptKeepsItsPinnedItems() throws {
        let pinned = item(.text("pinned"), pinned: true)
        let (service, archive) = try fixture(history: ClipboardHistory(items: [item(.text("loose")), pinned]))
        service.loadStoredHistory()
        try importSettings(saveToDisk: false, into: service)
        service.clearHistory(includingPinned: false)
        XCTAssertEqual(try archive.load().items.map(\.content), [.text("pinned")])
        XCTAssertTrue(service.savedHistoryKept)
    }

    func testClearingEverythingWhileTheFileIsKeptDeletesIt() throws {
        let (service, archive) = try fixture(history: ClipboardHistory(items: [item(.text("pinned"), pinned: true)]))
        service.loadStoredHistory()
        try importSettings(saveToDisk: false, into: service)
        service.clearHistory(includingPinned: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: archive.historyFile.path))
        XCTAssertFalse(service.savedHistoryKept)
    }

    func testErasingEverythingWhileTheFileIsKeptDeletesIt() throws {
        let (service, archive) = try fixture(history: ClipboardHistory(items: [item()]))
        service.loadStoredHistory()
        try importSettings(saveToDisk: false, into: service)
        service.eraseEverything()
        XCTAssertFalse(FileManager.default.fileExists(atPath: archive.historyFile.path))
        XCTAssertFalse(service.savedHistoryKept)
    }

    /// A saved file that cannot be read is still on disk, so it counts as kept (the caption must not say it is gone).
    func testAnUnreadableSavedFileCountsAsKeptWhenAnImportSwitchesStorageOff() throws {
        let (service, archive) = try fixture(history: ClipboardHistory(items: [item()]), read: { _ in throw CocoaError(.fileReadUnknown) })
        try importSettings(saveToDisk: false, into: service)
        XCTAssertTrue(FileManager.default.fileExists(atPath: archive.historyFile.path))
        XCTAssertTrue(service.savedHistoryKept)
    }

    /// When the erase fails the file is still there: the service keeps saying so and reports the error.
    func testAFailedEraseKeepsTheFileMarkedAsKept() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent("MacPocket.ClipboardErase." + UUID().uuidString)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let archive = ClipboardArchive(directory: parent.appendingPathComponent("Clipboard"))
        try archive.save(ClipboardHistory(items: [item()]))
        addTeardownBlock {
            try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: archive.directory.path)
            try? FileManager.default.removeItem(at: parent)
        }
        let defaults = temporaryDefaults()
        self.defaults = defaults
        var settings = ClipboardSettings()
        settings.saveToDisk = false
        settings.save(to: defaults)
        let service = ClipboardService(host: .idle, defaults: defaults, archive: archive,
                                       pasteboard: NSPasteboard(name: .init(parent.lastPathComponent)), pasteAccess: { .allowed })
        XCTAssertTrue(service.savedHistoryKept)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: archive.directory.path)
        service.clearHistory(includingPinned: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: archive.historyFile.path))
        XCTAssertTrue(service.savedHistoryKept)
        XCTAssertNotNil(service.lastError)
    }

    /// The same after a relaunch: the file is there from an earlier run and the memory holds only a stand-in.
    func testAFileKeptFromAnEarlierRunIsNotOverwrittenWhenDiskStorageComesBackOn() throws {
        let saved = ClipboardHistory(items: [item(.text("saved"))])
        let (first, archive) = try fixture(history: saved)
        first.loadStoredHistory()
        try importSettings(saveToDisk: false, into: first)
        let relaunched = ClipboardService(host: .idle, defaults: try XCTUnwrap(defaults), archive: archive, pasteboard: try XCTUnwrap(pasteboard),
                                          pasteAccess: { .allowed })
        XCTAssertFalse(relaunched.settings.saveToDisk)
        try importSettings(saveToDisk: true, into: relaunched)
        XCTAssertEqual(try archive.load(), saved)
        XCTAssertEqual(relaunched.history, saved)
    }

    /// Stopping the module lets go of a history saved to disk; a later save must not write the emptied one over it.
    func testModuleStopKeepsTheSavedHistory() throws {
        let history = ClipboardHistory(items: [item()])
        let (service, archive) = try fixture(history: history)
        service.loadStoredHistory()
        service.stopForModule()
        XCTAssertTrue(service.history.items.isEmpty, "The saved history is let go while the module is off")
        service.flushSave()
        XCTAssertEqual(try archive.load(), history)
    }

    /// Turning disk storage off moves the history into memory and erases the disk copy. While the module was off
    /// only an empty stand-in was in memory, so the saved history was erased with nothing kept.
    func testTurningDiskStorageOffWhileTheModuleIsStoppedKeepsTheHistory() throws {
        let history = ClipboardHistory(items: [item()])
        let (service, _) = try fixture(history: history)
        service.loadStoredHistory()
        service.stopForModule()
        service.setSaveToDisk(false)
        XCTAssertEqual(service.history, history)
    }

    func testTurningDiskStorageOffBeforeTheHistoryWasReadKeepsIt() throws {
        let history = ClipboardHistory(items: [item()])
        let (service, archive) = try fixture(history: history)
        service.setSaveToDisk(false)
        XCTAssertEqual(service.history, history)
        service.settings.saveToDisk = true
        XCTAssertEqual(try archive.load(), history)
    }

    /// A history file that could not be read (here: no permission) stays on disk as it was: the copies made after
    /// the failed read are kept in memory only, so they cannot replace the saved history and its pinned items.
    func testHistoryThatCouldNotBeReadIsNeverOverwritten() async throws {
        let probe = ClipboardWriteProbe()
        let (service, archive) = try fixture(history: ClipboardHistory(items: [item(pinned: true)]), onWrite: probe.write,
                                             read: { _ in throw CocoaError(.fileReadNoPermission) })
        let original = try Data(contentsOf: archive.historyFile)
        service.loadStoredHistory()
        XCTAssertNotNil(service.lastError, "The failed read is reported")

        try copyText("after the failed read", into: service)
        XCTAssertEqual(service.history.items.map(\.content), [.text("after the failed read")], "The copy is still kept in memory")
        service.saveInBackground()
        service.flushSave()

        XCTAssertTrue(probe.snapshots.isEmpty, "Nothing was written over the unread history")
        XCTAssertEqual(try Data(contentsOf: archive.historyFile), original)
    }

    /// Turning disk storage off and on again after a failed read must not write the in-memory history over it either.
    func testStorageSwitchAfterAFailedReadKeepsTheUnreadHistory() throws {
        let probe = ClipboardWriteProbe()
        let (service, archive) = try fixture(history: ClipboardHistory(items: [item()]), onWrite: probe.write,
                                             read: { _ in throw CocoaError(.fileReadUnknown) })
        let original = try Data(contentsOf: archive.historyFile)
        service.loadStoredHistory()
        try copyText("in memory", into: service)
        service.setSaveToDisk(false)
        service.settings.saveToDisk = true
        service.flushSave()
        XCTAssertTrue(probe.snapshots.isEmpty)
        XCTAssertEqual(try Data(contentsOf: archive.historyFile), original)
    }

    /// Clearing the shown history after a failed read must not delete the images the unread history points to.
    func testClearingAfterAFailedReadKeepsTheUnreadHistorysImages() throws {
        let image = ClipboardImageReference(fileName: "0123456789abcdef.png", pixelWidth: 1, pixelHeight: 1, byteCount: 3)
        let (service, archive) = try fixture(history: ClipboardHistory(items: [item(.image(image))]),
                                             read: { _ in throw CocoaError(.fileReadUnknown) })
        _ = try archive.storeImage(Data([1, 2, 3]), named: image.fileName)
        service.loadStoredHistory()
        service.clearHistory(includingPinned: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: archive.imageURL(image.fileName).path))
    }

    /// A file that no longer decodes is moved aside, so the history is saved again from then on.
    func testHistoryThatNoLongerDecodesIsSetAsideAndNewCopiesAreSaved() throws {
        let (service, archive) = try fixture()
        let damaged = Data("not a history".utf8)
        try damaged.write(to: archive.historyFile)
        service.loadStoredHistory()
        XCTAssertNotNil(service.lastError)
        XCTAssertEqual(try Data(contentsOf: archive.unreadableHistoryFile), damaged)

        try copyText("after the damaged file", into: service)
        service.flushSave()

        XCTAssertEqual(try archive.load().items.map(\.content), [.text("after the damaged file")])
    }

    /// Starting reads the saved history (up to 64 MB of text) on the storage queue, not on the main thread.
    func testStartingReadsTheSavedHistoryOffTheMainThread() async throws {
        let readOnMain = OSAllocatedUnfairLock<Bool?>(initialState: nil)
        let stored = ClipboardHistory(items: [item()])
        let (service, _) = try fixture(history: stored, read: { archive in
            readOnMain.withLock { $0 = Thread.isMainThread }
            return try archive.load()
        })
        service.start()
        await service.waitForPendingCaptures()
        service.stopForModule()

        XCTAssertEqual(readOnMain.withLock { $0 }, false)
    }

    /// Copies made while the saved history is read wait for it, then join it in the order they were made; a copy
    /// equal to a saved item refreshes that item. Nothing is written before the saved history is in.
    func testCopiesMadeWhileTheSavedHistoryIsReadAreAddedToIt() async throws {
        let gate = BlockingGate(), probe = ClipboardWriteProbe()
        let stored = ClipboardHistory(items: [item(.text("saved twice")), item(.text("pinned"), pinned: true)])
        let (service, archive) = try fixture(history: stored, onWrite: probe.write, read: { archive in
            gate.pass()
            return try archive.load()
        })
        service.runWithoutSystemHooksForTesting()
        service.loadStoredHistoryInBackground()
        await gate.reached()

        try copyText("new", into: service)
        try copyText("saved twice", into: service)
        XCTAssertTrue(service.history.items.isEmpty, "Copies wait for the saved history")
        service.saveInBackground()
        service.flushSave()
        XCTAssertTrue(probe.snapshots.isEmpty, "Nothing is written before the saved history is in")

        gate.open()
        await service.waitForPendingCaptures()

        XCTAssertEqual(service.history.items.map(\.content), [.text("saved twice"), .text("new"), .text("pinned")])
        XCTAssertEqual(service.history.items.filter(\.pinned).map(\.content), [.text("pinned")])
        service.flushSave()
        // The file keeps dates to the second, so the new copies' times are compared by content and order only.
        XCTAssertEqual(try archive.load().items.map(\.content), service.history.items.map(\.content))
    }

    /// A background read that fails leaves the unread file protected, as a failed read on the main thread does.
    func testABackgroundReadThatFailsKeepsTheUnreadHistory() async throws {
        let probe = ClipboardWriteProbe()
        let (service, archive) = try fixture(history: ClipboardHistory(items: [item()]), onWrite: probe.write,
                                             read: { _ in throw CocoaError(.fileReadNoPermission) })
        let original = try Data(contentsOf: archive.historyFile)
        service.runWithoutSystemHooksForTesting()
        service.loadStoredHistoryInBackground()
        try copyText("while reading", into: service)
        await service.waitForPendingCaptures()

        XCTAssertNotNil(service.lastError)
        XCTAssertEqual(service.history.items.map(\.content), [.text("while reading")])
        service.flushSave()
        XCTAssertTrue(probe.snapshots.isEmpty)
        XCTAssertEqual(try Data(contentsOf: archive.historyFile), original)
    }

    /// Turning clipboard history off while the saved history is read drops the read; nothing is written.
    func testTurningHistoryOffWhileReadingDropsTheRead() async throws {
        let gate = BlockingGate(), probe = ClipboardWriteProbe()
        let (service, archive) = try fixture(history: ClipboardHistory(items: [item()]), onWrite: probe.write, read: { archive in
            gate.pass()
            return try archive.load()
        })
        let original = try Data(contentsOf: archive.historyFile)
        service.runWithoutSystemHooksForTesting()
        service.loadStoredHistoryInBackground()
        await gate.reached()
        service.settings.enabled = false
        gate.open()
        await service.waitForPendingCaptures()

        XCTAssertTrue(service.history.items.isEmpty)
        XCTAssertTrue(probe.snapshots.isEmpty)
        XCTAssertEqual(try Data(contentsOf: archive.historyFile), original)
    }

    /// "Clear" pressed while the saved history is still being read applies to it once it is in, rather than being
    /// undone when it arrives.
    func testClearingWhileTheSavedHistoryIsReadClearsItWhenItArrives() async throws {
        for includingPinned in [false, true] {
            let gate = BlockingGate()
            let stored = ClipboardHistory(items: [item(.text("unpinned")), item(.text("pinned"), pinned: true)])
            let (service, archive) = try fixture(history: stored, read: { archive in
                gate.pass()
                return try archive.load()
            })
            service.runWithoutSystemHooksForTesting()
            service.loadStoredHistoryInBackground()
            await gate.reached()
            service.clearHistory(includingPinned: includingPinned)
            gate.open()
            await service.waitForPendingCaptures()

            let kept: [ClipboardContent] = includingPinned ? [] : [.text("pinned")]
            XCTAssertEqual(service.history.items.map(\.content), kept, "including pinned: \(includingPinned)")
            service.flushSave()
            XCTAssertEqual(try archive.load().items.map(\.content), kept, "including pinned: \(includingPinned)")
        }
    }

    private func pngImage() throws -> (png: Data, reference: ClipboardImageReference) {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 3, bitsPerSample: 8,
                                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                                 bytesPerRow: 0, bitsPerPixel: 0))
        rep.setColor(.systemTeal, atX: 1, y: 1)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        return (png, try XCTUnwrap(ClipboardImageEncoder.encode(png)).reference)
    }

    /// While the saved history is unread, an image file it may point to stays, even when the same image is copied
    /// and then dropped or removed from the history shown.
    func testImagesTheUnreadHistoryMayUseAreKept() async throws {
        let image = try pngImage()
        let (service, archive) = try fixture(history: ClipboardHistory(items: [item(.image(image.reference))]),
                                             read: { _ in throw CocoaError(.fileReadUnknown) })
        _ = try archive.storeImage(image.png, named: image.reference.fileName)
        let file = archive.imageURL(image.reference.fileName)
        service.loadStoredHistory()
        let board = try XCTUnwrap(pasteboard)

        board.clearContents()
        board.setData(image.png, forType: .png)
        service.poll()
        service.clearHistory(includingPinned: true) // Drops the copy still being prepared.
        await service.waitForPendingCaptures()
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "A dropped copy leaves the file alone")

        board.clearContents()
        board.setData(image.png, forType: .png)
        service.poll()
        await service.waitForPendingCaptures()
        let copied = try XCTUnwrap(service.history.items.first)
        service.remove(copied)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "Removing the copy leaves the file alone")
    }

    func testUnloadedServiceDoesNotOverwriteExistingArchiveOnFlush() throws {
        let history = ClipboardHistory(items: [item()])
        let (service, archive) = try fixture(history: history)
        let identity = try FileIdentity.read(archive.historyFile)
        service.flushSave()
        XCTAssertEqual(try FileIdentity.read(archive.historyFile), identity)
        XCTAssertEqual(try archive.load(), history)
    }

    func testRepeatedUnchangedFlushesAvoidThePreviousFourAtomicWrites() throws {
        let history = ClipboardHistory(items: (0..<200).map { item(.text("Fixture \($0)")) })
        let (service, archive) = try fixture(history: history)
        var identity = try FileIdentity.read(archive.historyFile)
        var legacyWrites = 0
        for _ in 0..<4 {
            try archive.save(history) // Previous flush implementation, reference only.
            let next = try FileIdentity.read(archive.historyFile)
            if next != identity { legacyWrites += 1 }
            identity = next
        }
        service.loadStoredHistory()
        var currentWrites = 0
        for _ in 0..<4 {
            service.flushSave()
            let next = try FileIdentity.read(archive.historyFile)
            if next != identity { currentWrites += 1 }
            identity = next
        }
        XCTAssertEqual(legacyWrites, 4)
        XCTAssertEqual(currentWrites, 0)
        XCTAssertEqual(try archive.load(), history)
        print("Clipboard unchanged flush comparison: legacy=\(legacyWrites), current=\(currentWrites) atomic file replacements")
    }

    func testChangedHistorySavesOnceAndNoOpMutationsDoNotRewriteIt() throws {
        let entry = item(.link(URL(string: "https://example.com/?utm_source=fixture&keep=1")!))
        let (service, archive) = try fixture(history: ClipboardHistory(items: [entry]))
        service.loadStoredHistory()
        let initial = try FileIdentity.read(archive.historyFile)
        service.setPinned(true, entry)
        service.cleanLink(entry)
        service.flushSave()
        let saved = try FileIdentity.read(archive.historyFile)
        XCTAssertNotEqual(saved, initial)
        XCTAssertEqual(try archive.load(), service.history)
        XCTAssertTrue(service.history.items[0].pinned)
        XCTAssertEqual(service.history.items[0].content, .link(URL(string: "https://example.com/?keep=1")!))
        service.setPinned(true, entry)
        service.remove(item())
        service.clearHistory(includingPinned: false)
        service.flushSave()
        XCTAssertEqual(try FileIdentity.read(archive.historyFile), saved)
        service.remove(entry)
        service.flushSave()
        XCTAssertEqual(try archive.load().items.count, 0)
    }

    func testFailedSaveRemainsPendingForRetry() throws {
        let entry = item()
        let (service, archive) = try fixture(history: ClipboardHistory(items: [entry]))
        service.loadStoredHistory()
        service.setPinned(true, entry)
        let backup = archive.directory.appendingPathExtension("backup")
        try FileManager.default.moveItem(at: archive.directory, to: backup)
        defer { try? FileManager.default.removeItem(at: backup) }
        try Data([0]).write(to: archive.directory) // A file blocks directory creation; no permission changes.
        service.flushSave()
        XCTAssertNotNil(service.lastError)
        try FileManager.default.removeItem(at: archive.directory)
        try FileManager.default.moveItem(at: backup, to: archive.directory)
        service.flushSave()
        XCTAssertTrue(try archive.load().items[0].pinned)
        let saved = try FileIdentity.read(archive.historyFile)
        service.flushSave()
        XCTAssertEqual(try FileIdentity.read(archive.historyFile), saved)
    }

    func testMemoryOnlyChangesPersistWhenDiskStorageIsEnabledAgain() throws {
        let image = ClipboardImageReference(fileName: "0123456789abcdef.png", pixelWidth: 1, pixelHeight: 1, byteCount: 3)
        let entry = item(.image(image))
        let (service, archive) = try fixture(history: ClipboardHistory(items: [entry]))
        _ = try archive.storeImage(Data([1, 2, 3]), named: image.fileName)
        service.loadStoredHistory()
        service.setSaveToDisk(false)
        service.setPinned(true, entry)
        service.flushSave()
        XCTAssertFalse(FileManager.default.fileExists(atPath: archive.directory.path))
        service.settings.saveToDisk = true
        XCTAssertTrue(try archive.load().items[0].pinned)
        XCTAssertEqual(try Data(contentsOf: archive.imageURL(image.fileName)), Data([1, 2, 3]))
        let attributes = try FileManager.default.attributesOfItem(atPath: archive.historyFile.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }

    func testEraseDoesNotRecreateAnEmptyArchiveOnFlush() throws {
        let (service, archive) = try fixture(history: ClipboardHistory(items: [item()]))
        service.loadStoredHistory()
        service.eraseEverything()
        service.flushSave()
        XCTAssertTrue(service.history.items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: archive.directory.path))
    }

    private func waitUntil(_ condition: @MainActor () throws -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while try !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(try condition())
    }

    func testAutomaticSaveRunsOffMainAndCoalescesChangesDuringAnInFlightWrite() async throws {
        let probe = ClipboardWriteProbe(pauseFirst: true)
        defer { probe.release() }
        let entry = item(.link(URL(string: "https://example.com/?utm_source=fixture&keep=1")!))
        let (service, archive) = try fixture(history: ClipboardHistory(items: [entry]), onWrite: probe.write)
        service.loadStoredHistory()
        service.setPinned(true, entry)
        service.saveInBackground()
        try await waitUntil { probe.snapshots.count == 1 }
        XCTAssertFalse(probe.wroteOnMain)
        for _ in 0..<20 { service.setPinned(false, entry); service.saveInBackground() }
        service.cleanLink(entry)
        service.saveInBackground()
        XCTAssertEqual(probe.snapshots.count, 1, "UI remains usable while the writer is blocked")
        probe.release()
        try await waitUntil { try archive.load() == service.history }
        service.flushSave()
        XCTAssertEqual(probe.snapshots.count, 2, "only the running snapshot and latest state are written")
        XCTAssertTrue(probe.snapshots[0].items[0].pinned)
        XCTAssertEqual(probe.snapshots[1], service.history)
        let saved = try FileIdentity.read(archive.historyFile)
        service.flushSave()
        XCTAssertEqual(try FileIdentity.read(archive.historyFile), saved)
    }

    func testAutomaticFailureKeepsChangesDirtyAndCanRetry() async throws {
        let probe = ClipboardWriteProbe(failFirst: true), entry = item()
        let (service, archive) = try fixture(history: ClipboardHistory(items: [entry]), onWrite: probe.write)
        service.loadStoredHistory()
        service.setPinned(true, entry)
        let original = try FileIdentity.read(archive.historyFile)
        service.saveInBackground()
        try await waitUntil { service.lastError != nil }
        XCTAssertEqual(try FileIdentity.read(archive.historyFile), original)
        service.saveInBackground()
        try await waitUntil { try archive.load().items[0].pinned }
        service.flushSave()
        XCTAssertEqual(probe.snapshots.count, 2)
        XCTAssertEqual(try archive.load(), service.history)
    }

    func testEraseWaitsForRunningWriteAndItsLateCallbackCannotRecreateArchive() async throws {
        let probe = ClipboardWriteProbe(pauseFirst: true), entry = item()
        defer { probe.release() }
        let (service, archive) = try fixture(history: ClipboardHistory(items: [entry]), onWrite: probe.write)
        service.loadStoredHistory()
        service.setPinned(true, entry)
        service.saveInBackground()
        try await waitUntil { probe.snapshots.count == 1 }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.02) { probe.release() }
        service.eraseEverything()
        try await Task.sleep(for: .milliseconds(20))
        service.flushSave()
        XCTAssertEqual(probe.snapshots.count, 1)
        XCTAssertTrue(service.history.items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: archive.directory.path))
    }

    func testMemoryOnlyTransitionDrainsRunningWriteAndNewDiskStateWins() async throws {
        let probe = ClipboardWriteProbe(pauseFirst: true), entry = item()
        defer { probe.release() }
        let (service, archive) = try fixture(history: ClipboardHistory(items: [entry]), onWrite: probe.write)
        service.loadStoredHistory()
        service.setPinned(true, entry)
        service.saveInBackground()
        try await waitUntil { probe.snapshots.count == 1 }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.02) { probe.release() }
        service.setSaveToDisk(false)
        service.setPinned(false, entry)
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertFalse(FileManager.default.fileExists(atPath: archive.directory.path))
        service.settings.saveToDisk = true
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(try archive.load(), service.history)
        XCTAssertFalse(try archive.load().items[0].pinned)
        XCTAssertEqual(probe.snapshots.count, 2)
    }

    func testExplicitFlushWaitsForRunningIdenticalSnapshotWithoutDuplicateWrite() async throws {
        let probe = ClipboardWriteProbe(pauseFirst: true), entry = item()
        defer { probe.release() }
        let (service, archive) = try fixture(history: ClipboardHistory(items: [entry]), onWrite: probe.write)
        service.loadStoredHistory()
        service.setPinned(true, entry)
        service.saveInBackground()
        try await waitUntil { probe.snapshots.count == 1 }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.02) { probe.release() }
        service.flushSave()
        XCTAssertTrue(try archive.load().items[0].pinned)
        try await Task.sleep(for: .milliseconds(20))
        service.flushSave()
        XCTAssertEqual(probe.snapshots.count, 1)
    }

    func testDiskStorageCanBeDisabledWhileCaptureIsDisabled() throws {
        let (service, archive) = try fixture(history: ClipboardHistory(items: [item()]))
        service.loadStoredHistory()
        service.settings.enabled = false
        service.setSaveToDisk(false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: archive.directory.path))
        service.settings.saveToDisk = true
        XCTAssertEqual(try archive.load(), service.history)
    }

    func testLateFailureCallbackCannotOverrideSuccessfulExplicitRetry() async throws {
        let probe = ClipboardWriteProbe(failFirst: true), entry = item()
        let (service, archive) = try fixture(history: ClipboardHistory(items: [entry]), onWrite: probe.write)
        service.loadStoredHistory()
        service.setPinned(true, entry)
        service.saveInBackground()
        service.flushSave() // Waits behind the first failing write and retries before its UI callback runs.
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertNil(service.lastError)
        XCTAssertTrue(try archive.load().items[0].pinned)
        XCTAssertEqual(probe.snapshots.count, 2)
    }
}

/// A deterministic slow/failing disk; mutable observations are protected by `lock`.
private final class ClipboardWriteProbe: @unchecked Sendable {
    private let lock = NSLock()
    private let gate = DispatchSemaphore(value: 0)
    private let pauseFirst: Bool
    private let failFirst: Bool
    private var recorded: [ClipboardHistory] = []
    private var mainThread = false
    init(pauseFirst: Bool = false, failFirst: Bool = false) {
        self.pauseFirst = pauseFirst
        self.failFirst = failFirst
    }
    var snapshots: [ClipboardHistory] { lock.withLock { recorded } }
    var wroteOnMain: Bool { lock.withLock { mainThread } }
    func release() { gate.signal() }
    func write(_ history: ClipboardHistory) throws {
        let count = lock.withLock {
            recorded.append(history)
            mainThread = mainThread || Thread.isMainThread
            return recorded.count
        }
        if count == 1, pauseFirst, gate.wait(timeout: .now() + 5) != .success { throw Failure.timedOut }
        if count == 1, failFirst { throw Failure.disk }
    }
    private enum Failure: Error { case disk, timedOut }
}
