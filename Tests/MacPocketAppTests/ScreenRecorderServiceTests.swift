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
        let service = ScreenRecorderService(defaults: temporaryDefaults(), fallbackFolder: fallback)

        await service.makeGIF(from: video, to: folder.appendingPathComponent("ejected/Recording.gif"), note: nil)

        let kept = fallback.appendingPathComponent("Recording.mov")
        XCTAssertEqual(service.lastFile?.path, kept.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: video.path))
        let message = try XCTUnwrap(service.message)
        XCTAssertTrue(message.contains(kept.path), message)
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

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("recorder-service-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }
}
