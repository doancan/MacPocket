import Foundation

/// Reads a pipe on a dispatch thread and hands on what arrives, in order. A read parks until every writer closes its
/// end, and parking the cooperative pool (one thread per core) would starve the watchdogs that end the processes.
final class PipeDrain: @unchecked Sendable {
    /// The most a pipe holds.
    private static let capacity = 65_536

    private let handle: FileHandle
    private let receive: @Sendable (Data) -> Void
    private let finished = DispatchSemaphore(value: 0)
    /// Held while a chunk is read and handed on, so two threads never swap chunks.
    private let reading = NSLock()

    /// `ended` runs once, after the last chunk, when every writer has closed the pipe.
    init(_ handle: FileHandle, queue: DispatchQueue = .global(qos: .utility),
         ended: @escaping @Sendable () -> Void = {}, receive: @escaping @Sendable (Data) -> Void) {
        self.handle = handle
        self.receive = receive
        let descriptor = handle.fileDescriptor
        // The thread waits in poll instead, so `finish` can read what is there without waiting too.
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        queue.async { [self] in
            repeat {
                var event = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
                while poll(&event, 1, -1) < 0, errno == EINTR {}
            } while readChunk() != .ended
            ended()
            finished.signal()
        }
    }

    /// Waits for end of file, but at most `limit`. What is in the pipe by then is handed on either way: on a busy Mac,
    /// or one that was asleep, the limit can pass before the reading thread gets its turn.
    func finish(limit: TimeInterval) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .utility).async { [self] in
                if finished.wait(timeout: .now() + limit) == .timedOut {
                    // No more than a full pipe: a leftover child may never stop writing.
                    var left = Self.capacity
                    while left > 0, case .chunk(let size) = readChunk() { left -= size }
                }
                done.resume()
            }
        }
    }

    private enum Reading: Equatable { case chunk(Int), nothing, ended }

    private func readChunk() -> Reading {
        reading.withLock {
            var bytes = [UInt8](repeating: 0, count: Self.capacity)
            let count = read(handle.fileDescriptor, &bytes, bytes.count)
            if count > 0 {
                receive(Data(bytes[..<count]))
                return .chunk(count)
            }
            return count < 0 && (errno == EAGAIN || errno == EINTR) ? .nothing : .ended
        }
    }
}
