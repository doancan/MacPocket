import Synchronization

/// A flag that is raised once, from any thread, and never lowered: cancellation and timeout markers shared between a
/// running operation and the code that stops it.
final class OneWayFlag: Sendable {
    private let raised = Atomic<Bool>(false)
    func set() { raised.store(true, ordering: .releasing) }
    var isSet: Bool { raised.load(ordering: .acquiring) }
}
