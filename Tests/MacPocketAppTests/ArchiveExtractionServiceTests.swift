import AppKit
import Foundation
import MacPocketTestSupport
import Testing
@testable import MacPocketApp
@testable import MacPocketCore

/// The order of a Finder request: which archives run, what the person sees, what is revealed. Extraction itself is
/// replaced; `ArchiveExtractorTests` covers it.
@MainActor @Suite struct ArchiveExtractionServiceTests {
    private static let folder = URL(fileURLWithPath: "/Volumes/Test/İndirilenler")
    private func archive(_ name: String) -> URL { Self.folder.appendingPathComponent(name) }

    @Test func archivesRunInOrderAndAreRevealedTogether() async {
        let interface = InterfaceRecorder()
        var running: [Bool] = []
        let service = makeService(interface, reportRunning: { running.append($0) })
        service.extract([archive("a.rar"), archive("film.part2.rar"), archive("film.part1.rar"), archive("a.rar")])
        await service.waitUntilIdle()
        #expect(interface.revealed == [[archive("a.rar.out"), archive("film.part2.rar.out")]])
        #expect(interface.failures.isEmpty && interface.shown.isEmpty, "a short extraction shows no panel")
        #expect(running == [true, false])
    }

    @Test func failuresAreReportedOnceAfterTheOthersFinish() async {
        let interface = InterfaceRecorder()
        let service = makeService(interface, extract: { archive, destination, _ in
            if archive.lastPathComponent != "ok.rar" { throw ArchiveExtractionError.passwordProtected }
            return destination.appendingPathComponent("ok")
        })
        service.extract([archive("x.rar"), archive("ok.rar"), archive("y.rar")])
        await service.waitUntilIdle()
        #expect(interface.revealed == [[archive("ok")]])
        #expect(interface.failures == [[.init(name: "x.rar", error: .passwordProtected), .init(name: "y.rar", error: .passwordProtected)]])
    }

    /// The panel appears once its wait is over, follows the progress, and its button stops everything.
    @Test func aLongExtractionShowsAPanelThatCancels() async {
        let interface = InterfaceRecorder()
        let service = makeService(interface, waitBeforePanel: {}, extract: { _, _, progress in
            progress(.init(writtenBytes: 5, totalBytes: 10))
            for await _ in AsyncStream<Void>.makeStream().stream {}
            throw ArchiveExtractionError.cancelled
        })
        service.extract([archive("a.rar"), archive("b.rar")])
        await interface.waitForPanel { $0.progress != nil }
        #expect(interface.shown.last?.count == 2 && interface.shown.last?.progress?.fraction == 0.5)
        interface.cancel?()
        await service.waitUntilIdle()
        #expect(interface.revealed.isEmpty && interface.failures.isEmpty, "the person's own cancel is not an error")
        #expect(Set(interface.shown.map(\.archive)) == [archive("a.rar")], "the waiting archive is not started")
        #expect(!interface.isPanelVisible)
        #expect(interface.returnsToFinder == 1)
    }

    @Test func aReadOnlyFolderIsAskedForOnce() async {
        let interface = InterfaceRecorder()
        let chosen = URL(fileURLWithPath: "/Users/test/Masaüstü")
        interface.chosenFolder = chosen
        let service = makeService(interface, extract: { archive, destination, _ in
            guard destination == chosen else { throw ArchiveExtractionError.destinationNotWritable }
            return destination.appendingPathComponent(archive.lastPathComponent)
        })
        service.extract([archive("a.rar"), archive("b.rar")])
        await service.waitUntilIdle()
        #expect(interface.folderQuestions == ["a.rar"])
        #expect(interface.revealed == [["a.rar", "b.rar"].map(chosen.appendingPathComponent)])
    }

    @Test func decliningAnotherFolderIsACancel() async {
        let interface = InterfaceRecorder()
        let service = makeService(interface, extract: { _, _, _ in throw ArchiveExtractionError.destinationNotWritable })
        service.extract([archive("a.rar")])
        await service.waitUntilIdle()
        #expect(interface.failures.isEmpty && interface.revealed.isEmpty)
    }

    @Test func anArchiveOpenedAfterACancelIsStillExtracted() async {
        let interface = InterfaceRecorder()
        let service = makeService(interface, waitBeforePanel: {}, extract: { archive, destination, _ in
            if archive.lastPathComponent == "a.rar" {
                for await _ in AsyncStream<Void>.makeStream().stream {}
                throw ArchiveExtractionError.cancelled
            }
            return destination.appendingPathComponent("b")
        })
        service.extract([archive("a.rar")])
        await interface.waitForPanel { _ in true }
        service.stop()
        service.extract([archive("b.rar")])
        await service.waitUntilIdle()
        #expect(interface.revealed == [[archive("b")]])
    }

    private func makeService(_ interface: InterfaceRecorder,
                             waitBeforePanel: @escaping @Sendable () async throws -> Void = { for await _ in AsyncStream<Void>.makeStream().stream {}; try Task.checkCancellation() },
                             reportRunning: @escaping @MainActor (Bool) -> Void = { _ in },
                             extract: @escaping ArchiveExtractionService.Extract = { archive, destination, _ in
                                 destination.appendingPathComponent(archive.lastPathComponent + ".out")
                             }) -> ArchiveExtractionService {
        ArchiveExtractionService(extract: extract, interface: interface, waitBeforePanel: waitBeforePanel, reportRunning: reportRunning)
    }
}

@MainActor
private final class InterfaceRecorder: ArchiveExtractionInterface {
    private(set) var shown: [ArchiveExtractionStatus] = []
    private(set) var isPanelVisible = false
    private(set) var cancel: (@MainActor () -> Void)?
    private(set) var revealed: [[URL]] = []
    private(set) var failures: [[ArchiveExtractionService.Failure]] = []
    private(set) var folderQuestions: [String] = []
    private(set) var returnsToFinder = 0
    var chosenFolder: URL?
    private let panels = AsyncStream<ArchiveExtractionStatus>.makeStream()

    func waitForPanel(_ matches: (ArchiveExtractionStatus) -> Bool) async {
        for await status in panels.stream where matches(status) { return }
    }

    func showProgress(_ status: ArchiveExtractionStatus, cancel: @escaping @MainActor () -> Void) {
        shown.append(status)
        self.cancel = cancel
        isPanelVisible = true
        panels.continuation.yield(status)
    }
    func hideProgress() { isPanelVisible = false }
    func chooseFolder(for archiveName: String) async -> URL? { folderQuestions.append(archiveName); return chosenFolder }
    func reveal(_ items: [URL]) { revealed.append(items) }
    func report(_ failures: [ArchiveExtractionService.Failure]) { self.failures.append(failures) }
    func returnToFinder() { returnsToFinder += 1 }
}

@MainActor @Suite struct ArchiveFinderIntegrationTests {
    @Test func theMenuItemReadsFilesFromThePasteboard() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let files = ["/tmp/a b.rar", "/tmp/ç.rar"].map { URL(fileURLWithPath: $0) }
        pasteboard.clearContents()
        pasteboard.writeObjects(files as [NSURL])
        var received: [URL] = []
        var error: NSString = ""
        ArchiveServiceProvider { received = $0 }.extractArchives(pasteboard, userData: "", error: &error)
        #expect(received.map(\.path) == files.map(\.path))
    }

    /// Info.plist names the method, the type and the port; a mismatch would only show in Finder.
    @Test func infoPlistMatchesTheCode() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/Info.plist"))
        let info = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let service = try #require((info["NSServices"] as? [[String: Any]])?.first)
        let message = try #require(service["NSMessage"] as? String)
        #expect(ArchiveServiceProvider { _ in }.responds(to: NSSelectorFromString("\(message):userData:error:")))
        #expect(service["NSPortName"] as? String == info["CFBundleName"] as? String)
        let documentTypes = try #require(info["CFBundleDocumentTypes"] as? [[String: Any]])
        #expect(documentTypes.count == 1, "no other type is claimed")
        #expect(documentTypes[0]["LSItemContentTypes"] as? [String] == ["com.rarlab.rar-archive"])
        #expect(documentTypes[0]["LSHandlerRank"] as? String == "Alternate", "another archive app keeps the type")
        #expect(service["NSSendFileTypes"] as? [String] == ["com.rarlab.rar-archive"])
    }

    @Test func aLaunchForAnArchiveOrTheMenuItemStaysInTheBackground() {
        func event(_ id: Int, reason: Int? = nil) -> NSAppleEventDescriptor {
            let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(id), targetDescriptor: nil,
                                               returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
            if let reason { event.setParam(NSAppleEventDescriptor(enumCode: OSType(reason)), forKeyword: keyAEPropData) }
            return event
        }
        #expect(PocketLaunch.isBackgroundLaunch(event(Int(kAEOpenDocuments))))
        #expect(PocketLaunch.isBackgroundLaunch(event(Int(kAEOpenApplication), reason: Int(keyAELaunchedAsServiceItem))))
        #expect(!PocketLaunch.isBackgroundLaunch(event(Int(kAEOpenApplication))))
        #expect(!PocketLaunch.isBackgroundLaunch(event(Int(kAEOpenApplication), reason: Int(keyAELaunchedAsLogInItem))))
        #expect(!PocketLaunch.isBackgroundLaunch(nil))
    }

    /// SwiftUI's Window > MacPocket opens the window without MacPocket's own code.
    @Test func aMenuCommandMakesTheWindowThePersons() {
        let center = NotificationCenter()
        PocketLaunch.windowRequested = false
        defer { PocketLaunch.windowRequested = false }
        PocketLaunch.observeMenuCommands(in: center)
        #expect(!PocketLaunch.windowRequested)
        center.post(name: NSMenu.willSendActionNotification, object: NSMenu())
        #expect(PocketLaunch.windowRequested)
    }

    /// The panel is on screen while the person clicks the Dock icon to get the main window.
    @Test func onlyARealWindowKeepsTheDockClickFromOpeningOne() {
        #expect(PocketLaunch.reopenShowsMainWindow([]))
        #expect(PocketLaunch.reopenShowsMainWindow([VisibleWindow(main: false)]))
        #expect(!PocketLaunch.reopenShowsMainWindow([VisibleWindow(main: false), VisibleWindow(main: true)]))
        #expect(!LiveArchiveExtractionInterface.makePanel(ArchiveProgressModel()).canBecomeMain)
    }

    /// The alert answers through its own button, without a modal session around it.
    @Test func theErrorWindowClosesByItsButton() throws {
        let alert = LiveArchiveExtractionInterface.makeAlert([.init(name: "a.rar", error: .damaged)])
        var closed = 0
        let window = ArchiveFailureWindow(alert) { _ in closed += 1 }
        #expect(!alert.window.canBecomeMain)
        try #require(window.alert.buttons.first).performClick(nil)
        #expect(closed == 1)
        #expect(NSApplication.shared.modalWindow == nil)
    }

    @Test func aWindowThePersonAsksForStaysOpen() {
        func closes(background: Bool, requested: Bool, shows: Bool) -> Bool {
            PocketLaunch.closesLaunchWindow(startedInBackground: background, windowRequested: requested, showsWindow: shows)
        }
        #expect(!closes(background: false, requested: false, shows: true))
        #expect(closes(background: false, requested: false, shows: false))
        #expect(closes(background: true, requested: false, shows: true))
        #expect(!closes(background: true, requested: true, shows: false))
    }
}

/// A window that counts as visible without being on screen.
private final class VisibleWindow: NSWindow {
    private var main = false
    convenience init(main: Bool) {
        self.init(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        self.main = main
    }
    override var isVisible: Bool { true }
    override var canBecomeMain: Bool { main }
}
