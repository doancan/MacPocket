import Foundation
import Testing
@testable import MacPocketCore

@Suite struct DeveloperStorageMeasurementsTests {
    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "speed-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func measuresAndLeavesNothingBehind() throws {
        let volume = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: volume) }
        let speed = DeveloperStorageMeasurements.writeSpeed(of: volume.path, bytes: 1 << 20)
        #expect((speed ?? 0) > 0)
        #expect(try FileManager.default.contentsOfDirectory(atPath: volume.path).isEmpty)
    }

    @Test func linksAndFilesAlreadyOnTheDriveAreNeverWrittenThrough() throws {
        let volume = try temporaryFolder()
        let elsewhere = try temporaryFolder()
        defer {
            try? FileManager.default.removeItem(at: volume)
            try? FileManager.default.removeItem(at: elsewhere)
        }
        // Old fixed names, as a link and as a file, stay exactly as they were.
        let target = elsewhere.appending(path: "important.txt")
        try Data("keep".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(atPath: volume.appending(path: ".macpocket-speed-test").path, withDestinationPath: target.path)
        try Data("mine".utf8).write(to: volume.appending(path: ".macpocket-speed-test-old"))
        _ = DeveloperStorageMeasurements.writeSpeed(of: volume.path, bytes: 1 << 20)
        #expect(try String(contentsOf: target, encoding: .utf8) == "keep")
        #expect(try String(contentsOf: volume.appending(path: ".macpocket-speed-test-old"), encoding: .utf8) == "mine")
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: volume.path)) == [".macpocket-speed-test", ".macpocket-speed-test-old"])
    }

    @Test func theTestBlockIsNotARepeatingPattern() {
        let block = DeveloperStorageMeasurements.randomBlock()
        #expect(block.count == DeveloperStorageMeasurements.speedTestBlock)
        #expect(Array(block[0..<256]) != Array(block[256..<512]))
    }
}
