import XCTest
import MacPocketCore
@testable import MacPocketApp

@MainActor
final class DeveloperStorageRowsTests: XCTestCase {
    private func row(_ tool: DeveloperStorageTool) -> DeveloperStorageLocationModel.ToolRow {
        .init(tool: tool, location: "/x/\(tool.rawValue)", size: .unknown, measuring: true, isPresent: true, entry: nil)
    }

    func testAToolWhoseFolderIsMissingLeavesTheList() {
        let rows = [row(.xcodeArchives), row(.goBuildCache)]
        let result = DeveloperStorageLocationModel.applying(measured: nil, to: .xcodeArchives, in: rows)
        XCTAssertEqual(result.map(\.tool), [.goBuildCache])
    }

    func testAMeasuredFolderKeepsItsSize() {
        let result = DeveloperStorageLocationModel.applying(measured: .known(0), to: .goBuildCache, in: [row(.goBuildCache)])
        XCTAssertEqual(result.first?.size, .known(0))
        XCTAssertEqual(result.first?.measuring, false)
    }

    func testAPartialMeasurementStaysPartial() {
        let result = DeveloperStorageLocationModel.applying(measured: .partial(10), to: .goBuildCache, in: [row(.goBuildCache)])
        XCTAssertEqual(result.first?.size, .partial(10))
    }

    func testARowMeasuredAgainDoesNotPlanWithItsOldSize() {
        var remeasured = row(.xcodeArchives)
        remeasured.size = .known(100)
        var measured = row(.goBuildCache)
        measured.size = .known(5)
        measured.measuring = false
        let sizes = DeveloperStorageLocationModel.plannedSizes([remeasured, measured])
        XCTAssertEqual(sizes[.xcodeArchives], .unknown)
        XCTAssertEqual(sizes[.goBuildCache], .known(5))
    }

    func testAMovedToolWithoutItsFolderIsNotShownAsEmpty() {
        let entry = DeveloperStorageEntry(tool: .xcodeArchives, originalValue: nil, originalLocation: "/x/old",
                                          relativePath: "MacPocket Developer/Xcode Archives", appliedValue: "/Volumes/W/x",
                                          phase: .active, dataCopied: true, movedAt: Date(timeIntervalSince1970: 0))
        let moved = DeveloperStorageLocationModel.ToolRow(tool: .xcodeArchives, location: "/Volumes/W/x", size: .unknown, measuring: true,
                                                          isPresent: true, entry: entry)
        let result = DeveloperStorageLocationModel.applying(measured: nil, to: .xcodeArchives, in: [moved])
        XCTAssertEqual(result.first?.size, .unknown, "a folder missing because the drive is away is not a measured zero")
        XCTAssertEqual(result.first?.measuring, false)
    }

    func testADriveIsMeasuredOnceHoweverOftenThePageAsks() async {
        let counter = MeasurementCounter()
        let service = DeveloperStorageService(mountedVolumes: { [] }, measureWriteSpeed: { _ in counter.measure(500_000_000) })
        async let first = service.writeSpeed(ofVolume: "A", mountPath: "/Volumes/A")
        async let second = service.writeSpeed(ofVolume: "A", mountPath: "/Volumes/A")
        let speeds = await [first, second]
        XCTAssertEqual(speeds, [500_000_000, 500_000_000])
        _ = await service.writeSpeed(ofVolume: "A", mountPath: "/Volumes/A")
        XCTAssertEqual(counter.count, 1, "an in-flight or finished measurement is reused")
        _ = await service.writeSpeed(ofVolume: "B", mountPath: "/Volumes/B")
        XCTAssertEqual(counter.count, 2, "another drive is measured on its own")
    }

    func testADriveThatCouldNotBeWrittenIsTriedAgain() async {
        let counter = MeasurementCounter()
        let service = DeveloperStorageService(mountedVolumes: { [] }, measureWriteSpeed: { _ in counter.measure(nil) })
        _ = await service.writeSpeed(ofVolume: "A", mountPath: "/Volumes/A")
        _ = await service.writeSpeed(ofVolume: "A", mountPath: "/Volumes/A")
        XCTAssertEqual(counter.count, 2)
    }

    private func drive(_ path: String, uuid: String) -> SystemDataExternalVolumes.Volume {
        SystemDataExternalVolumes.Volume(url: URL(fileURLWithPath: path), isLocal: true, isInternal: false, isReadOnly: false,
                                         isRootFileSystem: false, isTimeMachineDestination: false, uuid: uuid)
    }

    func testOnlyADifferentSetOfDrivesReloadsThePage() {
        let one = drive("/Volumes/One", uuid: "U1")
        let renamed = drive("/Volumes/Two", uuid: "U1")
        let other = drive("/Volumes/Other", uuid: "U2")
        XCTAssertEqual(DeveloperStorageLocationModel.driveIdentities([one]), DeveloperStorageLocationModel.driveIdentities([renamed]))
        XCTAssertNotEqual(DeveloperStorageLocationModel.driveIdentities([one]), DeveloperStorageLocationModel.driveIdentities([one, other]))
    }
}

/// Counts write-speed measurements; called from detached tasks.
private final class MeasurementCounter: @unchecked Sendable {
    // Guarded by `lock`.
    private let lock = NSLock()
    private var calls = 0
    var count: Int { lock.withLock { calls } }
    func measure(_ value: Double?) -> Double? {
        lock.withLock { calls += 1 }
        return value
    }
}
