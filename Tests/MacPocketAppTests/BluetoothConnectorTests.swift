import XCTest
@testable import MacPocketApp

final class BluetoothConnectorTests: XCTestCase {
    func testAnAccessoryThatNeverAnswersEndsAsTimedOut() async {
        let result = await BluetoothConnector.setConnected(true, address: "00:11:22:33:44:55", limit: .milliseconds(100)) { _, _ in
            Thread.sleep(forTimeInterval: 2)
            return .success(())
        }
        guard case .failure(.timedOut) = result else { return XCTFail("expected a time-out, got \(result)") }
    }

    func testAnAnswerInTimeIsPassedThrough() async {
        let result = await BluetoothConnector.setConnected(false, address: "00:11:22:33:44:55", limit: .seconds(5)) { connected, _ in
            connected ? .success(()) : .failure(.notPermitted)
        }
        guard case .failure(.notPermitted) = result else { return XCTFail("expected the operation's answer, got \(result)") }
    }
}
