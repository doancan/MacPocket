import Foundation
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

@MainActor
final class PublicIPServiceTests: XCTestCase {
    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var value = Date(timeIntervalSinceReferenceDate: 0)
        var now: Date { lock.withLock { value } }
        func advance(_ seconds: TimeInterval) { lock.withLock { value.addTimeInterval(seconds) } }
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int { lock.withLock { value } }
        func increment() { lock.withLock { value += 1 } }
    }

    func testOpeningAgainWithinTheLifetimeDoesNotAskAgain() async {
        let clock = Clock(), calls = Counter()
        let service = PublicIPService(fetch: { calls.increment(); return "203.0.113.7" }, now: { clock.now })
        await service.refreshIfDue(on: "home")
        clock.advance(PublicIPState.lifetime / 2)
        await service.refreshIfDue(on: "home")
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(service.state.result(on: "home"), .address("203.0.113.7"))
        await service.refreshIfDue(on: "office")
        XCTAssertEqual(calls.count, 2, "Another network asks again")
    }

    func testAFailedLookupIsShownAndRetriedLater() async {
        let clock = Clock(), calls = Counter()
        let service = PublicIPService(fetch: { calls.increment(); throw PublicIPLookup.LookupError.unavailable }, now: { clock.now })
        await service.refreshIfDue(on: "home")
        await service.refreshIfDue(on: "home")
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(service.state.result(on: "home"), .failed)
        clock.advance(PublicIPState.retryDelay)
        await service.refreshIfDue(on: "home")
        XCTAssertEqual(calls.count, 2)
    }

    func testANetworkChangeAsksAtOnceWhileTheOldRequestIsStillOpen() async {
        let calls = Counter()
        let (gate, open) = AsyncStream<Void>.makeStream()
        let service = PublicIPService(fetch: {
            calls.increment()
            if calls.count == 1 { for await _ in gate { break } }
            return "203.0.113.7"
        })
        let first = Task { await service.refreshIfDue(on: "home") }
        while calls.count == 0 { await Task.yield() }
        await service.refreshIfDue(on: "office")
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(service.state.result(on: "office"), .address("203.0.113.7"))
        open.yield()
        await first.value
    }

    func testClosingThePopoverMidRequestRecordsNothing() async {
        let service = PublicIPService(fetch: { throw CancellationError() })
        await service.refreshIfDue(on: "home")
        XCTAssertNil(service.state.result(on: "home"))
        XCTAssertFalse(service.loading)
    }
}
