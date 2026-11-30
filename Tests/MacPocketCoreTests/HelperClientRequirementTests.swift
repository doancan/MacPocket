import Foundation
import MacPocketShared
import Security
import XCTest

/// The privileged helper decides who may call it from one requirement string. A release helper that has no
/// signing team must never fall back to trusting its bundle identifier: any local process can sign itself with
/// that identifier and would then reach a root daemon.
final class HelperClientRequirementTests: XCTestCase {
    private let release = PocketIdentity.releaseBundleIdentifier
    private let development = PocketIdentity.developmentBundleIdentifier

    func testSignedHelperPinsTheAppleTeam() {
        XCTAssertEqual(HelperClientRequirement.requirement(identifier: release, team: "ABCDE12345", isDevelopment: false),
                       "anchor apple generic and identifier \"com.doancan.MacPocket\" and certificate leaf[subject.OU] = \"ABCDE12345\"")
        XCTAssertEqual(HelperClientRequirement.requirement(identifier: development, team: "ABCDE12345", isDevelopment: true),
                       "anchor apple generic and identifier \"com.doancan.MacPocket.dev\" and certificate leaf[subject.OU] = \"ABCDE12345\"")
    }

    func testReleaseHelperWithoutATeamTrustsNobody() {
        XCTAssertNil(HelperClientRequirement.requirement(identifier: release, team: nil, isDevelopment: false))
        XCTAssertNil(HelperClientRequirement.requirement(identifier: release, team: "", isDevelopment: false))
    }

    func testAMalformedTeamIsTreatedAsMissing() {
        for team in ["abc", "ABCDE1234", "ABCDE123456", "ABCDE1234\"", "ABCDE 1234", "ABCDE12345 or true"] {
            XCTAssertNil(HelperClientRequirement.requirement(identifier: release, team: team, isDevelopment: false), team)
        }
    }

    func testOnlyTheDevelopmentBuildMayFallBackToTheIdentifier() {
        XCTAssertEqual(HelperClientRequirement.requirement(identifier: development, team: nil, isDevelopment: true),
                       "identifier \"com.doancan.MacPocket.dev\"")
        XCTAssertNil(HelperClientRequirement.requirement(identifier: development, team: nil, isDevelopment: false),
                     "a helper that is not the development one never falls back")
    }

    func testEveryRequirementIsValidSyntax() throws {
        let strings = [HelperClientRequirement.requirement(identifier: release, team: "ABCDE12345", isDevelopment: false),
                       HelperClientRequirement.requirement(identifier: development, team: nil, isDevelopment: true)]
        for string in strings {
            var compiled: SecRequirement?
            let status = SecRequirementCreateWithString(try XCTUnwrap(string) as CFString, SecCSFlags(), &compiled)
            XCTAssertEqual(status, errSecSuccess, string ?? "")
        }
    }
}
