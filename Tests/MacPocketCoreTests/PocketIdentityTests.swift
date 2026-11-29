import XCTest
import MacPocketShared
@testable import MacPocketCore

final class PocketIdentityTests: XCTestCase {
    func testOnlyTheDevelopmentIdentifierAndItsChildrenAreDevelopment() {
        XCTAssertTrue(PocketIdentity.isDevelopment(bundleIdentifier: "com.doancan.MacPocket.dev"))
        XCTAssertTrue(PocketIdentity.isDevelopment(bundleIdentifier: "com.doancan.MacPocket.dev.Widget"), "the Dev widget")
        XCTAssertTrue(PocketIdentity.isDevelopment(bundleIdentifier: "com.doancan.MacPocket.dev.FanHelper"))
        XCTAssertFalse(PocketIdentity.isDevelopment(bundleIdentifier: "com.doancan.MacPocket"))
        XCTAssertFalse(PocketIdentity.isDevelopment(bundleIdentifier: "com.doancan.MacPocket.Widget"))
        XCTAssertFalse(PocketIdentity.isDevelopment(bundleIdentifier: "com.doancan.MacPocket.developer"), "a prefix alone is not enough")
        XCTAssertFalse(PocketIdentity.isDevelopment(bundleIdentifier: "com.apple.dt.xctest.tool"))
        XCTAssertFalse(PocketIdentity.isDevelopment(bundleIdentifier: nil))
    }

    /// Tests, the probe and the release app share the release identities, which existing installations rely on.
    func testReleaseIdentitiesAreUnchanged() {
        XCTAssertFalse(PocketIdentity.isDevelopment)
        XCTAssertEqual(PocketIdentity.appBundleIdentifier, "com.doancan.MacPocket")
        XCTAssertEqual(PocketIdentity.displayName, "MacPocket")
        XCTAssertEqual(PocketIdentity.supportDirectory.lastPathComponent, "MacPocket")
        XCTAssertEqual(PocketIdentity.supportPathInHome, "Library/Application Support/MacPocket")
        XCTAssertEqual(MacPocketHelperConstants.machServiceName, "com.doancan.MacPocket.FanHelper")
        XCTAssertEqual(MacPocketHelperConstants.daemonPlistName, "com.doancan.MacPocket.FanHelper.plist")
    }

    func testEveryStoreLivesInTheIdentitysFolder() {
        let folder = PocketIdentity.supportDirectory.standardizedFileURL.path
        XCTAssertTrue(ClipboardArchive.standard.directory.standardizedFileURL.path.hasPrefix(folder))
        XCTAssertTrue(SystemDataHistoryStore.defaultURL.standardizedFileURL.path.hasPrefix(folder))
        XCTAssertTrue(SystemDataArchiver.defaultManifest.standardizedFileURL.path.hasPrefix(folder))
        XCTAssertTrue(SystemDataSummary.fileURL.standardizedFileURL.path.hasPrefix(folder))
        XCTAssertTrue(SystemDataSummary.realHomeFileURL()?.path.hasSuffix("Library/Application Support/MacPocket/system-data-summary.json") ?? false)
    }
}
