import XCTest
@testable import MacPocketApp

final class FreezerAppRowTests: XCTestCase {
    private func app(_ pid: pid_t, _ name: String, path: String? = nil, version: String? = nil) -> FreezerAppRow.Source {
        FreezerAppRow.Source(pid: pid, bundleID: "id.\(pid)", name: name, bundleURL: path.map { URL(fileURLWithPath: $0) },
                             version: version, isActive: false)
    }

    func testUniqueNamesShowNoDetail() {
        let rows = FreezerAppRow.rows(from: [app(2, "Safari", path: "/Applications/Safari.app"), app(1, "Mail")])
        XCTAssertEqual(rows.map(\.source.name), ["Mail", "Safari"])
        XCTAssertEqual(rows.map(\.detail), [nil, nil])
    }

    func testTwoCopiesWithTheSameNameShowWhereTheyLiveAndTheirVersion() {
        let rows = FreezerAppRow.rows(from: [
            app(10, "Google Chrome", path: "/Applications/Google Chrome.app", version: "131.0"),
            app(20, "Google Chrome", path: "/Volumes/Test/Google Chrome.app", version: "130.0"),
        ])
        XCTAssertEqual(rows.count, 2, "both copies stay listed: each is its own process")
        XCTAssertTrue(rows[0].detail?.hasPrefix("/Applications · ") == true)
        XCTAssertTrue(rows[0].detail?.contains("131.0") == true)
        XCTAssertTrue(rows[1].detail?.hasPrefix("/Volumes/Test · ") == true)
        XCTAssertFalse(rows[0].detail?.contains("PID") == true)
    }

    func testIdenticalCopiesFallBackToTheProcessID() {
        let rows = FreezerAppRow.rows(from: [
            app(31, "Chrome", path: "/Applications/Chrome.app", version: "1"),
            app(30, "Chrome", path: "/Applications/Chrome.app", version: "1"),
        ])
        XCTAssertEqual(rows.map(\.source.pid), [30, 31])
        XCTAssertTrue(rows[0].detail?.hasSuffix("PID 30") == true)
        XCTAssertTrue(rows[1].detail?.hasSuffix("PID 31") == true)
    }

    func testCopiesWithoutABundleLocationStillDiffer() {
        let rows = FreezerAppRow.rows(from: [app(5, "Shim"), app(6, "Shim")])
        XCTAssertEqual(rows.map(\.detail), ["PID 5", "PID 6"])
    }
}
