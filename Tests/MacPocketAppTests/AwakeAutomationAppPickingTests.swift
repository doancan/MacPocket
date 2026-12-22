import XCTest
@testable import MacPocketApp
import MacPocketCore

final class AwakeAutomationAppPickingTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("AwakePicking-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeBundle(named name: String, identifier: String?) throws -> URL {
        let bundle = root.appendingPathComponent(name + ".app", isDirectory: true)
        let contents = bundle.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        var info: [String: Any] = ["CFBundleName": name, "CFBundlePackageType": "APPL"]
        if let identifier { info["CFBundleIdentifier"] = identifier }
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        return bundle
    }

    func testReadableBundleIsAddedWithoutAWarning() throws {
        let app = try makeBundle(named: "Foo", identifier: "com.example.foo")
        let result = AwakeAutomationAppPicking.add(urls: [app], to: AwakeAutomationSettings())
        XCTAssertEqual(result.settings.applicationIDs, ["com.example.foo"])
        XCTAssertEqual(result.settings.applicationNames["com.example.foo"], "Foo")
        XCTAssertFalse(result.hadUnreadableBundle)
    }

    func testUnreadableBundleIsReportedAndSkipped() throws {
        let broken = try makeBundle(named: "Broken", identifier: nil)
        let result = AwakeAutomationAppPicking.add(urls: [broken], to: AwakeAutomationSettings())
        XCTAssertTrue(result.settings.applicationIDs.isEmpty)
        XCTAssertTrue(result.hadUnreadableBundle)
    }

    func testTheWarningFollowsTheLatestPickOnly() throws {
        let broken = try makeBundle(named: "Broken", identifier: nil)
        let good = try makeBundle(named: "Foo", identifier: "com.example.foo")
        let first = AwakeAutomationAppPicking.add(urls: [broken], to: AwakeAutomationSettings())
        XCTAssertTrue(first.hadUnreadableBundle)
        let second = AwakeAutomationAppPicking.add(urls: [good], to: first.settings)
        XCTAssertFalse(second.hadUnreadableBundle, "a later valid pick must not keep the old warning")
    }
}
