import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

final class OnboardingRequestTitleTests: XCTestCase {
    /// macOS shows a prompt for some permissions only; for the others, and after a refusal, the button opens System Settings.
    func testTheButtonSaysWhatItDoes() {
        let prompts = OnboardingPermission.allCases.filter(\.hasSystemPrompt)
        XCTAssertFalse(prompts.isEmpty)
        for permission in OnboardingPermission.allCases {
            XCTAssertEqual(permission.requestTitle(for: .notGranted),
                           prompts.contains(permission) ? String(localized: "İzin Ver") : String(localized: "Ayarlarda Aç"))
            XCTAssertEqual(permission.requestTitle(for: .denied), String(localized: "Ayarlarda Aç"))
        }
    }
}
