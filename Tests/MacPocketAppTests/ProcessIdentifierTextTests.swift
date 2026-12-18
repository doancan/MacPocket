import XCTest
@testable import MacPocketCore

/// A PID is an identifier to paste into `kill` or `lsof -p`: interpolated as a number into localized text it picked
/// up the region's grouping ("PID 99.300").
final class ProcessIdentifierTextTests: XCTestCase {
    func testNoEnglishStringFormatsAPIDAsANumber() throws {
        let table = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/en.lproj/Localizable.strings")
        let english = try XCTUnwrap(NSDictionary(contentsOf: table) as? [String: String])
        let numeric = try NSRegularExpression(pattern: #"PID %(\d+\$)?(l{0,2}[du])"#)
        let offenders = english.keys.filter { numeric.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }
        XCTAssertEqual(offenders.sorted(), [], "interpolate String(pid) so the PID is not grouped")
    }

    func testErrorMessagesKeepThePIDUngroupedInAGroupingRegion() {
        let message = ProcessMonitorError.protectedProcess(99_300).errorDescription ?? ""
        XCTAssertTrue(message.contains("99300"), message)
    }
}
