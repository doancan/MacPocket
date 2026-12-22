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
        let directory = try PageRenderHarness.outputDirectory(for: self)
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

/// A disk image mounted after the scan is checked again right before it would be deleted for good.
@MainActor
final class InstallerDeletionTests: XCTestCase {
    func testADiskImageMountedSinceTheScanOrOfUnknownStateIsKeptAndNamed() async throws {
        let base = try XCTUnwrap(existingCanonicalPath(FileManager.default.temporaryDirectory))
        let folder = URL(fileURLWithPath: base).appendingPathComponent("installers-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["Open.dmg", "Setup.pkg"] { try Data(count: 4096).write(to: folder.appendingPathComponent(name)) }
        let scan = try await InstallerFileScanner.scan(folders: [folder], mountedImages: [])
        let model = ApplicationWorkspaceModel()
        model.installerFiles = scan.files
        model.installerState = .loaded
        let removed = Locked<[String]>([])
        model.removeInstallers = { requests in
            removed.mutate { $0 += requests.map(\.url.lastPathComponent) }
            return requests.map { FileTrashResult(source: $0.url, trashURL: nil, error: nil, mode: .deletePermanently) }
        }
        let openPath = folder.appendingPathComponent("Open.dmg").path
        model.mountedDiskImages = { [openPath] }
        await model.deleteInstallers(Set(model.installerFiles.map(\.id)))
        XCTAssertEqual(removed.value, ["Setup.pkg"])
        XCTAssertTrue(model.failure?.contains("Open.dmg") == true, model.failure ?? "nil")
        XCTAssertEqual(model.installerFiles.map(\.name), ["Open.dmg"])

        model.mountedDiskImages = { nil }
        await model.deleteInstallers(Set(model.installerFiles.map(\.id)))
        XCTAssertEqual(removed.value, ["Setup.pkg"], "an unknown mount state deletes no disk image")
        XCTAssertTrue(model.failure?.contains("Open.dmg") == true, model.failure ?? "nil")
    }
}

private final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value { lock.withLock { stored } }
    func mutate(_ change: (inout Value) -> Void) { lock.withLock { change(&stored) } }
}
