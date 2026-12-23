import MacPocketCore
import MacPocketTestSupport
import XCTest
@testable import MacPocketApp

@MainActor
final class ScreenRecorderServiceTests: XCTestCase {
    /// The recordings folder can be gone when the GIF is made: its disk was ejected, say.
    func testAGIFThatCannotBeWrittenKeepsTheVideoInTheFallbackFolderAndNamesThePlace() async throws {
        let folder = try temporaryFolder()
        let video = folder.appendingPathComponent("MacPocket Recording.mov")
        try await TestMovie.write(to: video, width: 64, height: 64, seconds: 1, framesPerSecond: 30)
        let fallback = folder.appendingPathComponent("Movies", isDirectory: true)
        let service = ScreenRecorderService(defaults: temporaryDefaults(), fallbackFolder: fallback, edges: edges())

        await service.makeGIF(from: video, to: folder.appendingPathComponent("ejected/Recording.gif"), note: nil)

        let kept = fallback.appendingPathComponent("Recording.mov")
        XCTAssertEqual(service.lastFile?.path, kept.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: video.path))
        let message = try XCTUnwrap(service.message)
        XCTAssertTrue(message.contains(kept.path), message)
        XCTAssertFalse(message.contains("RecordingGIFWriter"), message)
        XCTAssertEqual(notices, [.failure(message, file: kept)])
    }

    func testAKeptVideoGoesToTheRecordingsFolderWhenItIsThere() throws {
        let folder = try temporaryFolder()
        let video = folder.appendingPathComponent("temporary.mov")
        try Data("video".utf8).write(to: video)
        let kept = ScreenRecorderService.keepVideo(video, insteadOf: folder.appendingPathComponent("Recording.gif"),
                                                   fallback: folder.appendingPathComponent("Movies", isDirectory: true))
        XCTAssertEqual(kept.path, folder.appendingPathComponent("Recording.mov").path)
        XCTAssertEqual(try Data(contentsOf: kept), Data("video".utf8))
    }

    func testAKeptVideoNeverReplacesOneInTheFallbackFolder() throws {
        let folder = try temporaryFolder()
        let video = folder.appendingPathComponent("temporary.mov")
        try Data("new".utf8).write(to: video)
        let earlier = folder.appendingPathComponent("Recording.mov")
        try Data("earlier".utf8).write(to: earlier)
        let kept = ScreenRecorderService.keepVideo(video, insteadOf: folder.appendingPathComponent("ejected/Recording.gif"), fallback: folder)
        XCTAssertEqual(kept.lastPathComponent, "Recording (2).mov")
        XCTAssertEqual(try Data(contentsOf: earlier), Data("earlier".utf8))
    }

    /// No folder takes the video: it stays where it was recorded, and that is the file the person is shown.
    func testAVideoThatCannotBeMovedStaysWhereItIs() throws {
        let folder = try temporaryFolder()
        let video = folder.appendingPathComponent("temporary.mov")
        try Data("video".utf8).write(to: video)
        let kept = ScreenRecorderService.keepVideo(video, insteadOf: folder.appendingPathComponent("ejected/Recording.gif"),
                                                   fallback: video.appendingPathComponent("not-a-folder", isDirectory: true))
        XCTAssertEqual(kept, video)
        XCTAssertTrue(FileManager.default.fileExists(atPath: video.path))
    }

    // MARK: - A GIF from the last video

    func testAGIFFromTheLastVideoGetsAFreeNameAndLeavesTheVideo() async throws {
        let (service, video) = try await serviceWithLastVideo()
        let taken = video.deletingPathExtension().appendingPathExtension("gif")
        try Data("earlier".utf8).write(to: taken)
        await service.makeGIFFromLastVideo()
        let gif = try XCTUnwrap(service.lastFile)
        XCTAssertEqual(gif.lastPathComponent, "Recording (2).gif")
        XCTAssertTrue(FileManager.default.fileExists(atPath: gif.path))
        XCTAssertEqual(try Data(contentsOf: taken), Data("earlier".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: video.path))
        XCTAssertNil(service.message)
        XCTAssertEqual(notices.map(\.file), [gif])
        XCTAssertFalse(service.isSaving || service.transitioning)
    }

    func testStoppingAGIFFromTheLastVideoChangesNothing() async throws {
        let (service, video) = try await serviceWithLastVideo()
        let making = Task { await service.makeGIFFromLastVideo() }
        while service.gifProgress == nil { await Task.yield() }
        service.cancelGIF()
        await making.value
        XCTAssertEqual(service.lastFile, video)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: video.deletingLastPathComponent().path), [video.lastPathComponent])
        XCTAssertNil(service.message)
        XCTAssertEqual(notices, [])
    }

    func testAGIFThatFailsFromTheLastVideoLeavesTheVideo() async throws {
        let (service, video) = try await serviceWithLastVideo()
        try Data("not a movie".utf8).write(to: video)
        await service.makeGIFFromLastVideo()
        XCTAssertEqual(service.lastFile, video)
        XCTAssertEqual(try Data(contentsOf: video), Data("not a movie".utf8))
        let message = try XCTUnwrap(service.message)
        XCTAssertEqual(notices, [.failure(message)])
    }

    private func serviceWithLastVideo() async throws -> (ScreenRecorderService, URL) {
        let folder = try temporaryFolder()
        let recorded = folder.appendingPathComponent("temporary.mov")
        try await TestMovie.write(to: recorded, width: 1_280, height: 720, seconds: 2, framesPerSecond: 30)
        let service = ScreenRecorderService(defaults: temporaryDefaults(), fallbackFolder: folder.appendingPathComponent("Movies"), edges: edges())
        await service.makeGIF(from: recorded, to: folder.appendingPathComponent("ejected/Recording.gif"), note: nil)
        notices = []
        return (service, try XCTUnwrap(service.lastFile))
    }

    func testOpeningAMissingRecordingsFolderMakesItFirst() throws {
        let folder = try temporaryFolder().appendingPathComponent("Recordings", isDirectory: true)
        let service = ScreenRecorderService(defaults: temporaryDefaults(), edges: edges())
        service.settings.folder = folder.path
        XCTAssertEqual(service.folderToOpen()?.path, folder.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertNil(service.message)
    }

    func testAFolderThatCannotBeMadeIsNotOpened() throws {
        let file = try temporaryFolder().appendingPathComponent("file")
        try Data().write(to: file)
        let service = ScreenRecorderService(defaults: temporaryDefaults(), edges: edges())
        service.settings.folder = file.appendingPathComponent("Recordings").path
        XCTAssertNil(service.folderToOpen())
        XCTAssertNotNil(service.message)
    }

    // MARK: - What the person is told

    func testAStartThatFailsAwayFromThePageIsAnnouncedOnce() async throws {
        let service = runningService(edges(captureAccess: false))
        await service.begin()
        let message = try XCTUnwrap(service.message)
        XCTAssertEqual(notices, [.failure(message)])
        XCTAssertFalse(service.isRecording)
    }

    func testAPickThatFailsIsAnnouncedOnce() async throws {
        let service = runningService(edges(pick: { throw CocoaError(.fileReadUnknown) }))
        await service.begin()
        let message = try XCTUnwrap(service.message)
        XCTAssertEqual(notices, [.failure(message)])
    }

    func testACancelledPickSaysNothing() async {
        for pick in [{ throw CancellationError() }, { nil }] as [() throws -> RecordingTarget?] {
            let service = runningService(edges(pick: pick))
            await service.begin()
            XCTAssertNil(service.message)
            XCTAssertEqual(notices, [])
        }
    }

    func testAFailureTheOpenPageShowsIsNotRepeated() async {
        let service = runningService(edges(captureAccess: false, appIsActive: true))
        service.pageVisible = true
        await service.begin()
        XCTAssertNotNil(service.message)
        XCTAssertEqual(notices, [])
    }

    /// The page's window can stay in sight while another app is in use.
    func testAFailureIsAnnouncedWhileAnotherAppIsInUse() async {
        let service = runningService(edges(captureAccess: false, appIsActive: false))
        service.pageVisible = true
        await service.begin()
        XCTAssertEqual(notices.count, 1)
    }

    func testANewRecordingTakesBackTheEarlierNotice() async {
        let service = runningService(edges(pick: { nil }))
        await service.begin()
        XCTAssertEqual(dismissals, 1)
    }

    private var notices: [RecordingNotice] = []
    private var dismissals = 0

    private func edges(captureAccess: Bool = true, appIsActive: Bool = false,
                       pick: @escaping () throws -> RecordingTarget? = { nil }) -> ScreenRecorderEdges {
        ScreenRecorderEdges(notifier: RecordingNotifier(show: { self.notices.append($0) }, dismiss: { self.dismissals += 1 }),
                            captureAccess: { captureAccess }, pickTarget: { _ in try pick() }, appIsActive: { appIsActive })
    }

    /// Started without a shortcut, so nothing is registered with the system.
    private func runningService(_ edges: ScreenRecorderEdges) -> ScreenRecorderService {
        let service = ScreenRecorderService(defaults: temporaryDefaults(), edges: edges)
        service.settings.shortcut = nil
        service.start()
        XCTAssertTrue(service.moduleRunning)
        return service
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("recorder-service-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }
}
