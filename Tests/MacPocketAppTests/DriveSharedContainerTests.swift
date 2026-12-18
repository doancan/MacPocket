import XCTest
import MacPocketCore
@testable import MacPocketApp

final class DriveSharedContainerTests: XCTestCase {
    private func capacity(_ name: String, total: Int64, free: Int64) -> VolumeCapacity {
        VolumeCapacity(name: name, totalBytes: total, availableBytes: free, importantAvailableBytes: free)
    }

    /// Two APFS volumes in one container report the container's size and free space each: shown twice, the drive
    /// looks twice as big.
    func testVolumesOfOneAPFSContainerShareOneCapacityRow() {
        let drive = EjectDrive(id: "disk6", identity: "ssd", name: "SSD", connection: "Thunderbolt", capacity: 2_000, volumes: [
            EjectVolume(id: "disk7s1", name: "Work", mountPath: "/Volumes/Work"),
            EjectVolume(id: "disk7s2", name: "Backup", mountPath: "/Volumes/Backup"),
            EjectVolume(id: "disk6s3", name: "Exchange", mountPath: "/Volumes/Exchange", content: "Microsoft Basic Data"),
        ])
        let rows = DriveDetails.capacityRows(of: drive) { path in
            switch path {
            case "/Volumes/Work": self.capacity("Work", total: 1_500, free: 600)
            case "/Volumes/Backup": self.capacity("Backup", total: 1_500, free: 600)
            default: self.capacity("Exchange", total: 500, free: 100)
            }
        }
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.map(\.capacity.totalBytes).reduce(0, +), 2_000, "the rows add up to the drive")
        XCTAssertEqual(rows.first?.capacity.name, "Work, Backup")
        XCTAssertEqual(rows.first?.capacity.availableBytes, 600)
        XCTAssertEqual(rows.last?.capacity.name, "Exchange")
    }

    func testPartitionsOfThePhysicalDiskKeepTheirOwnRows() {
        let drive = EjectDrive(id: "disk4", identity: "stick", name: "Stick", connection: "USB", capacity: 1_000, volumes: [
            EjectVolume(id: "disk4s1", name: "A", mountPath: "/Volumes/A"),
            EjectVolume(id: "disk4s2", name: "B", mountPath: "/Volumes/B"),
        ])
        let rows = DriveDetails.capacityRows(of: drive) { self.capacity(($0 as NSString).lastPathComponent, total: 500, free: 100) }
        XCTAssertEqual(rows.map(\.capacity.name), ["A", "B"])
    }
}
