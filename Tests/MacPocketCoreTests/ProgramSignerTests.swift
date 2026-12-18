import XCTest
@testable import MacPocketCore

final class ProgramSignerTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("signer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    func testMacOSProgramsAreSignedByApple() {
        XCTAssertEqual(ProgramSignatureReader.read(path: "/bin/ls"), .apple)
    }

    func testAnAdHocSignatureNamesNobody() async throws {
        let copy = folder.appendingPathComponent("tool")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: copy)
        let result = try await BoundedProcess.run("/usr/bin/codesign", ["--force", "--sign", "-", copy.path], timeout: 30)
        try XCTSkipIf(result.status != 0, "codesign could not sign the copy: \(result.errorOutput)")
        XCTAssertEqual(ProgramSignatureReader.read(path: copy.path), .adHoc)
    }

    func testAFileWithoutASignatureIsUnsigned() throws {
        let file = folder.appendingPathComponent("plain")
        try Data([0xCF, 0xFA, 0xED, 0xFE, 0, 0, 0, 0]).write(to: file)
        XCTAssertTrue(ProgramSignatureReader.read(path: file.path).isAnonymous || ProgramSignatureReader.read(path: file.path) == .unknown)
        XCTAssertEqual(ProgramSignatureReader.read(path: folder.appendingPathComponent("missing").path), .unknown)
    }

    func testTheTeamNameComesFromTheCertificate() {
        XCTAssertEqual(ProgramSignatureReader.organization(fromCertificateSummary: "Developer ID Application: Example Ltd (AB12CD34EF)"), "Example Ltd")
        XCTAssertEqual(ProgramSignatureReader.organization(fromCertificateSummary: "Apple Development: Jane Doe (Z9Y8X7)"), "Jane Doe")
        XCTAssertNil(ProgramSignatureReader.organization(fromCertificateSummary: "Software Signing"))
    }
}

final class StartupItemReviewTests: XCTestCase {
    private struct NoStatus: LegacyPlistStatusReading {
        func status(ofLegacyPlist url: URL) -> LoginItemStatus { .notFound }
    }

    private func item(_ arguments: [String], signer: ProgramSigner = .apple) throws -> StartupItem {
        let context = StartupItems.Context(overrides: LaunchdOverrides(), status: NoStatus(), owners: StartupOwnerResolver(applications: []),
                                           pathIsMissing: { _ in false }, signer: { _ in signer })
        let data = try PropertyListSerialization.data(fromPropertyList: ["Label": "com.example.job", "ProgramArguments": arguments],
                                                      format: .xml, options: 0)
        return try StartupItems.parse(data, url: URL(fileURLWithPath: "/x.plist"), scope: .userAgent, context: context)
    }

    func testTheSignerOfTheProgramIsShown() throws {
        XCTAssertEqual(try item(["/Applications/Tool.app/Contents/MacOS/tool"], signer: .developerID(team: "Example Ltd")).signer,
                       .developerID(team: "Example Ltd"))
        XCTAssertFalse(try item(["/Applications/Tool.app/Contents/MacOS/tool"], signer: .developerID(team: nil)).needsReview)
    }

    /// The shell is Apple's, but what runs is the script: it carries no signature.
    func testAScriptBehindAnAppleInterpreterIsUnsigned() throws {
        let job = try item(["/bin/zsh", "/Users/me/bin/job.sh"])
        XCTAssertEqual(job.signer, .script)
        XCTAssertTrue(job.needsReview)
    }

    func testAnonymousOrTemporaryProgramsNeedALook() throws {
        XCTAssertTrue(try item(["/Users/me/.hidden/agent"], signer: .developerID(team: nil)).needsReview)
        XCTAssertTrue(try item(["/private/tmp/agent"], signer: .developerID(team: nil)).needsReview)
        XCTAssertTrue(try item(["/Users/Shared/agent"], signer: .developerID(team: nil)).needsReview)
        XCTAssertTrue(try item(["/opt/tool/agent"], signer: .adHoc).needsReview)
        XCTAssertFalse(try item(["/usr/libexec/agent"]).needsReview)
    }
}
