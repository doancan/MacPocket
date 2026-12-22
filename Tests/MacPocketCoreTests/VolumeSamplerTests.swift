import Darwin
import Synchronization
import XCTest
@testable import MacPocketCore
import MacPocketTestSupport

/// Capacity reads in the order they started.
private final class ReadLog: Sendable {
    private let log = Mutex<[String]>([])
    func record(_ path: String) { log.withLock { $0.append(path) } }
    var paths: [String] { log.withLock { $0 } }
}

private final class Flag: Sendable {
    private let value = Mutex(false)
    func set() { value.withLock { $0 = true } }
    var isSet: Bool { value.withLock { $0 } }
}

final class VolumeSamplerTests: XCTestCase {
    private static let share = "/Volumes/NAS"

    /// Mount list "/" plus one network share whose capacity read waits on `gate`. Records every capacity read.
    private func access(gate: BlockingGate?, reads: ReadLog) -> VolumeAccess {
        VolumeAccess(
            mounts: { [MountEntry(path: "/", isLocal: true), MountEntry(path: Self.share, isLocal: false)] },
            capacity: { path in
                reads.record(path)
                if path == Self.share { gate?.pass() }
                return VolumeSpace(name: path == "/" ? "Macintosh HD" : "NAS",
                                      totalBytes: 1_000, availableBytes: path == "/" ? 400 : 700)
            },
            importantAvailable: { path in path == "/" ? 450 : nil })
    }

    private func storedReads() -> (hook: @Sendable (String) -> Void, stored: AsyncStream<String>) {
        let (stream, continuation) = AsyncStream<String>.makeStream()
        return ({ continuation.yield($0) }, stream)
    }

    func testShareThatNeverAnswersDoesNotHoldTheSample() async throws {
        let gate = BlockingGate()
        defer { gate.open() }
        let reads = ReadLog()
        let monitor = SystemMonitor(volumeAccess: access(gate: gate, reads: reads))

        let first = try await monitor.snapshot()
        await gate.reached()
        let second = try await monitor.snapshot()

        XCTAssertEqual(first.volumes.map(\.path), ["/"])
        XCTAssertEqual(second.volumes.map(\.path), ["/"])
        XCTAssertEqual(second.volumes.first?.availableBytes, 450, "local free space still includes purgeable space")
        XCTAssertEqual(reads.paths.filter { $0 == Self.share }.count, 1)
    }

    func testStuckShareIsNotReadAgainUntilItAnswers() async {
        let gate = BlockingGate()
        defer { gate.open() }
        let reads = ReadLog()
        let (hook, stored) = storedReads()
        let shares = NetworkVolumeReads(access: access(gate: gate, reads: reads), readStored: hook)
        let start = Date(timeIntervalSinceReferenceDate: 0)

        XCTAssertTrue(shares.volumes(at: [Self.share], now: start).isEmpty)
        await gate.reached()
        let longAfter = start.addingTimeInterval(NetworkVolumeReads.refreshInterval * 4)
        XCTAssertTrue(shares.volumes(at: [Self.share], now: longAfter).isEmpty)
        XCTAssertEqual(reads.paths, [Self.share])

        gate.open()
        for await _ in stored { break }
        let answered = shares.volumes(at: [Self.share], now: start.addingTimeInterval(1))
        XCTAssertEqual(answered.map(\.path), [Self.share])
        XCTAssertEqual(answered.first?.availableBytes, 700)
        XCTAssertEqual(reads.paths, [Self.share], "a share that just answered is not read again before its interval")
    }

    func testShareKeepsItsNumbersWhileARefreshIsOutUntilTheAnswerLimit() async {
        let reads = ReadLog()
        let (hook, stored) = storedReads()
        let gate = BlockingGate()
        defer { gate.open() }
        let firstReadDone = Flag()
        let base = access(gate: nil, reads: reads)
        let access = VolumeAccess(
            mounts: base.mounts,
            capacity: { path in
                // The first read answers at once; the refresh after it hangs.
                let space = base.capacity(path)
                if firstReadDone.isSet { gate.pass() }
                return space
            },
            importantAvailable: base.importantAvailable)
        let shares = NetworkVolumeReads(access: access, readStored: hook)
        let start = Date(timeIntervalSinceReferenceDate: 0)

        _ = shares.volumes(at: [Self.share], now: start)
        for await _ in stored { break }
        firstReadDone.set()

        let refresh = start.addingTimeInterval(NetworkVolumeReads.refreshInterval)
        XCTAssertEqual(shares.volumes(at: [Self.share], now: refresh).map(\.path), [Self.share])
        await gate.reached()
        let withinLimit = refresh.addingTimeInterval(NetworkVolumeReads.answerLimit - 1)
        XCTAssertEqual(shares.volumes(at: [Self.share], now: withinLimit).map(\.path), [Self.share])
        let pastLimit = refresh.addingTimeInterval(NetworkVolumeReads.answerLimit)
        XCTAssertTrue(shares.volumes(at: [Self.share], now: pastLimit).isEmpty)
        XCTAssertEqual(reads.paths.count, 2)
    }

    func testShareIsReadAgainWhenTheClockIsSetBack() async {
        let reads = ReadLog()
        let firstRead = expectation(description: "the first read is stored")
        let secondRead = expectation(description: "the share is read again")
        let stored = Mutex(0)
        let shares = NetworkVolumeReads(access: access(gate: nil, reads: reads), readStored: { _ in
            let count = stored.withLock { $0 += 1; return $0 }
            (count == 1 ? firstRead : secondRead).fulfill()
        })
        let start = Date(timeIntervalSinceReferenceDate: 10_000)

        _ = shares.volumes(at: [Self.share], now: start)
        await fulfillment(of: [firstRead], timeout: 10)
        _ = shares.volumes(at: [Self.share], now: start.addingTimeInterval(-3_600))
        // Without the fix no second read starts; the bound only turns that wait into a failure.
        await fulfillment(of: [secondRead], timeout: 10)
        XCTAssertEqual(reads.paths, [Self.share, Self.share])
    }

    func testMountTableKeepsBrowsableMountsAndMarksNetworkOnes() {
        XCTAssertEqual(MountTable.volume(path: "/", flags: UInt32(MNT_LOCAL | MNT_ROOTFS)),
                       MountEntry(path: "/", isLocal: true))
        XCTAssertEqual(MountTable.volume(path: "/Volumes/NAS", flags: UInt32(MNT_NODEV | MNT_NOSUID)),
                       MountEntry(path: "/Volumes/NAS", isLocal: false))
        XCTAssertNil(MountTable.volume(path: "/System/Volumes/Data", flags: UInt32(MNT_LOCAL | MNT_DONTBROWSE)))
        XCTAssertNil(MountTable.volume(path: "/System/Volumes/Data/home", flags: UInt32(MNT_DONTBROWSE)))
        XCTAssertTrue(MountTable.browsable().contains(MountEntry(path: "/", isLocal: true)))
    }
}
