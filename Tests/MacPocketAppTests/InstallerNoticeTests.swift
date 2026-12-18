import XCTest
@testable import MacPocketCore
@testable import MacPocketApp

@MainActor
final class InstallerNoticeTests: XCTestCase {
    /// A folder the scan could not read must not look like an empty one.
    func testAnUnreadableFolderIsNamedInsteadOfReadingAsEmpty() {
        let result = InstallerFileScanner.Result(files: [], unreadable: [URL(fileURLWithPath: "/Users/me/Downloads")], diskImagesUnchecked: false)
        let notice = ApplicationWorkspaceModel.installerNotice(result)
        XCTAssertEqual(notice?.contains("Downloads"), true, notice ?? "nil")
    }

    func testDiskImagesLeftOutAreSaidAndACompleteScanSaysNothing() {
        XCTAssertNotNil(ApplicationWorkspaceModel.installerNotice(.init(files: [], unreadable: [], diskImagesUnchecked: true)))
        XCTAssertNil(ApplicationWorkspaceModel.installerNotice(.init(files: [], unreadable: [], diskImagesUnchecked: false)))
    }

    func testRenderInstallerNotice() throws {
        let directory = try PageRenderHarness.outputDirectory()
        PageRenderHarness.withPlainChrome(self)
        let model = ApplicationWorkspaceModel()
        model.installerState = .loaded
        model.installerNotice = ApplicationWorkspaceModel.installerNotice(
            .init(files: [], unreadable: [URL(fileURLWithPath: NSHomeDirectory() + "/Downloads")], diskImagesUnchecked: true))
        let leftovers = ApplicationLeftoversModel()
        let variants = [PageRenderHarness.Variant(name: "light", width: 1_000, height: 700, dark: false),
                        PageRenderHarness.Variant(name: "dark", width: 1_000, height: 700, dark: true)]
        try PageRenderHarness.render(ApplicationsOverview(model: model, leftovers: leftovers, working: false, reviewUnused: {},
                                                          showInstallers: {}, trashAllInstallers: {}).padding(),
                                     name: "installers-card", into: directory, variants: variants)
        try PageRenderHarness.render(InstallerFilesSheet(model: model), name: "installers-sheet", into: directory,
                                     variants: variants.map { .init(name: $0.name, width: 620, height: 480, dark: $0.dark) })
    }
}
