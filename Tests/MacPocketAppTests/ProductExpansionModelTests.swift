import SystemExtensions
import XCTest
@testable import MacPocketApp
import MacPocketNetworkPolicy
import MacPocketTestSupport

@MainActor final class ProductExpansionModelTests: XCTestCase {
    private func defaults() -> UserDefaults {
        temporaryDefaults()
    }
    func testUnreadableNetworkRulesArePreservedUntilExplicitReset() throws {
        let defaults = defaults(), corrupt = Data("invalid-policy".utf8)
        defaults.set(corrupt, forKey: "MacPocket.internetControl.policy")
        let model = InternetControlModel(defaults: defaults)
        XCTAssertFalse(model.policyReadable)
        XCTAssertEqual(defaults.data(forKey: "MacPocket.internetControl.policy"), corrupt)
        model.resetUnreadablePolicy()
        XCTAssertTrue(model.policyReadable)
        let repaired = try XCTUnwrap(defaults.data(forKey: "MacPocket.internetControl.policy"))
        XCTAssertTrue(try AppNetworkPolicy.decode(repaired).rules.isEmpty)
        XCTAssertFalse(model.policyApplied)
        defaults.set("invalid-type", forKey: "MacPocket.internetControl.policy")
        XCTAssertFalse(InternetControlModel(defaults: defaults).policyReadable)
        XCTAssertEqual(defaults.string(forKey: "MacPocket.internetControl.policy"), "invalid-type")
    }
    /// The page still loads the filter's state when Activate is pressed: the activation's answer must reach the page.
    func testActivatingWhileThePageLoadsDoesNotLeaveItBusy() async throws {
        final class Page { var model: InternetControlModel?; var submitted: [OSSystemExtensionRequest] = [] }
        let page = Page()
        let model = InternetControlModel(defaults: defaults(), packaged: true, loadFilter: { page.model?.activate() },
                                         submit: { page.submitted.append($0) })
        page.model = model
        defer { page.model = nil }
        await model.reload()
        XCTAssertTrue(model.busy)
        let activation = try XCTUnwrap(page.submitted.first)
        model.request(activation, didFinishWithResult: .completed)
        for _ in 0..<100 where model.busy { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertFalse(model.busy)
        XCTAssertTrue(model.extensionReady)
    }
}
