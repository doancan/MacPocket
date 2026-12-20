import Foundation
import Synchronization
import XCTest

/// A temporary `UserDefaults` store that records the keys read through it. The typed getters (`string`, `bool`,
/// `data`…) go through `object(forKey:)`.
///
/// Settings listeners reload only when a key in a type's `storageKeys` changes, so `assertReads` checks that a
/// `load` reads nothing outside that list.
public final class RecordingDefaults: UserDefaults, @unchecked Sendable {
    // Written and read on the test's thread only; `UserDefaults` itself is not final, hence unchecked.
    private let reads = Mutex<Set<String>>([])
    public var keysRead: Set<String> { reads.withLock { $0 } }
    public func reset() { reads.withLock { $0 = [] } }
    override public func object(forKey defaultName: String) -> Any? {
        reads.withLock { _ = $0.insert(defaultName) }
        return super.object(forKey: defaultName)
    }
}

public extension XCTestCase {
    /// A recording store over `temporaryDefaultsStore()`, deleted when the test ends.
    func recordingDefaults() throws -> RecordingDefaults {
        try XCTUnwrap(RecordingDefaults(suiteName: temporaryDefaultsStore().suiteName))
    }

    /// Fails when `load` reads a key outside `keys`, or reads nothing at all.
    func assertReads(_ defaults: RecordingDefaults, within keys: [String], _ load: () -> Void,
                     file: StaticString = #filePath, line: UInt = #line) {
        defaults.reset()
        load()
        XCTAssertFalse(defaults.keysRead.isEmpty, "the recording saw no reads", file: file, line: line)
        XCTAssertEqual(defaults.keysRead.subtracting(keys), [], file: file, line: line)
    }
}
