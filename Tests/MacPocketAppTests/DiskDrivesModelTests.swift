import XCTest
import MacPocketCore
@testable import MacPocketApp

final class DiskDrivesModelTests: XCTestCase {
    private func drive(mountedAt path: String?) -> EjectDrive {
        EjectDrive(id: "disk4", identity: "disk4|Stick|64000000000", name: "Stick", connection: "USB", capacity: 64_000_000_000,
                   volumes: [EjectVolume(id: "disk4s1", name: "Stick", mountPath: path)])
    }

    /// "Bağla" keeps the drive's identity but adds a mount path; the card's free space must follow it.
    func testMountingAVolumeChangesWhatTheDetailsDependOn() {
        let unmounted = DiskDrivesModel.detailsKey([drive(mountedAt: nil)])
        let mounted = DiskDrivesModel.detailsKey([drive(mountedAt: "/Volumes/Stick")])
        XCTAssertNotEqual(unmounted, mounted)
        XCTAssertEqual(mounted, DiskDrivesModel.detailsKey([drive(mountedAt: "/Volumes/Stick")]))
    }
}
