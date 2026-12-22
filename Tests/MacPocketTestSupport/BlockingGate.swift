import Foundation

/// Holds synchronous work on a background thread until the test opens the gate, and tells the test when the work
/// got there. For seams that cannot await, such as an Accessibility read or a window move.
public final class BlockingGate: Sendable {
    private let opened = DispatchSemaphore(value: 0)
    private let arrivals: AsyncStream<Void>
    private let arrival: AsyncStream<Void>.Continuation

    public init() {
        (arrivals, arrival) = AsyncStream.makeStream()
    }

    /// Called by the held work: reports that it arrived, then blocks until `open()`. Once open, it stays open.
    public func pass() {
        arrival.yield()
        opened.wait()
        opened.signal()
    }

    /// Returns once the work has reached the gate.
    public func reached() async {
        for await _ in arrivals { return }
    }

    public func open() {
        opened.signal()
    }
}
