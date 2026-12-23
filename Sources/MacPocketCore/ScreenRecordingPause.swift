import CoreMedia
import Foundation

/// The times a recording was paused, on the capture clock, and where each captured sample goes in the file so the
/// file plays as if the pauses never happened. Video, system audio and the microphone all use this one timeline, so
/// they stay in step after every resume.
public struct RecordingPauseTimeline: Equatable, Sendable {
    public struct Pause: Equatable, Sendable {
        public let start: CMTime
        /// Nil while the recording is still paused.
        public fileprivate(set) var end: CMTime?
    }

    public private(set) var pauses: [Pause] = []

    public init() {}

    public var isPaused: Bool { pauses.last.map { $0.end == nil } ?? false }

    /// Ignored while already paused, or for a time before the last resume.
    public mutating func pause(at time: CMTime) {
        guard !isPaused, time.isNumeric, pauses.last?.end.map({ time >= $0 }) ?? true else { return }
        pauses.append(Pause(start: time, end: nil))
    }

    /// Ignored unless paused. A resume at the moment of the pause leaves no pause behind.
    public mutating func resume(at time: CMTime) {
        guard isPaused, time.isNumeric, let last = pauses.last else { return }
        guard time > last.start else {
            pauses.removeLast()
            return
        }
        pauses[pauses.count - 1].end = time
    }

    /// Where a sample captured at `start` lasting `duration` goes in the file: earlier by the pauses before it. Nil
    /// when any part of it was captured while paused; a buffer of sound that runs into a pause is dropped whole, so
    /// the sound after the resume never overlaps it.
    public func outputTime(start: CMTime, duration: CMTime) -> CMTime? {
        let length = duration.isNumeric && duration > .zero ? duration : .zero
        let end = start + length
        var paused = CMTime.zero
        for pause in pauses {
            // A video frame has no length: it is in a pause from the pause's first moment on.
            let before = length > .zero ? end <= pause.start : start < pause.start
            if before { break }
            guard let pauseEnd = pause.end, start >= pauseEnd else { return nil }
            paused = paused + (pauseEnd - pause.start)
        }
        return start - paused
    }

    /// Where the file ends for a stop at `time`: a stop while paused ends it where the pause began.
    public func outputEnd(stoppedAt time: CMTime) -> CMTime {
        var end = time
        if let last = pauses.last, last.end == nil { end = min(time, last.start) }
        let paused = pauses.reduce(CMTime.zero) { total, pause in
            guard let pauseEnd = pause.end, pauseEnd <= end else { return total }
            return total + (pauseEnd - pause.start)
        }
        return end - paused
    }
}

/// The recording time shown to the person: wall-clock time since the start, without the pauses.
public struct RecordingClock: Equatable, Sendable {
    public let startedAt: Date
    public private(set) var pausedTotal: TimeInterval = 0
    /// When the current pause began; nil while recording.
    public private(set) var pausedAt: Date?

    public init(startedAt: Date) {
        self.startedAt = startedAt
    }

    public var isPaused: Bool { pausedAt != nil }

    /// Where a running timer starts counting so it shows the recorded time; while paused, the timer stops at
    /// `pausedAt`.
    public var timerStart: Date { startedAt.addingTimeInterval(pausedTotal) }

    public func elapsed(at now: Date) -> TimeInterval {
        max(0, (pausedAt ?? now).timeIntervalSince(timerStart))
    }

    public mutating func pause(at now: Date) {
        guard pausedAt == nil else { return }
        pausedAt = now
    }

    public mutating func resume(at now: Date) {
        guard let pausedAt else { return }
        pausedTotal += max(0, now.timeIntervalSince(pausedAt))
        self.pausedAt = nil
    }
}
