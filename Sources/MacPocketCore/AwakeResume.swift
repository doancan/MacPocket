import Foundation

/// What a manual keep-awake session needs to be started again after MacPocket quit, the Mac restarted or the
/// user logged out. Automation- and Focus-owned sessions are never recorded: their conditions are evaluated
/// again at launch, which is the only meaningful way to resume "while an app runs" style modes.
public struct AwakeResumeRecord: Codable, Equatable, Sendable {
    public let keepDisplayAwake: Bool
    /// Absolute end of a timed session; nil means "until the user stops it".
    public let endsAt: Date?

    public init(keepDisplayAwake: Bool, endsAt: Date?) {
        self.keepDisplayAwake = keepDisplayAwake
        self.endsAt = endsAt
    }

    public init(session: AwakeSession) {
        self.init(keepDisplayAwake: session.keepDisplayAwake, endsAt: session.endsAt)
    }
}

public enum AwakeResume {
    /// Opt-in; off unless the user turns it on.
    public static let enabledKey = "MacPocket.power.awakeResume"
    public static let recordKey = "MacPocket.power.awakeResumeRecord"
    /// A session with less than this left is not worth restarting.
    public static let minimumRemainingSeconds: Double = 1

    public enum Decision: Equatable, Sendable {
        /// Start again; `durationSeconds` nil means until stopped.
        case resume(durationSeconds: Double?, keepDisplayAwake: Bool)
        case skip
    }

    /// Pure: whether to start a session at launch, from the stored record bytes, the clock and the setting.
    /// A missing, undecodable or inconsistent record never resumes.
    public static func decide(recordData: Data?, now: Date, enabled: Bool) -> Decision {
        guard enabled, let recordData,
              let record = try? JSONDecoder().decode(AwakeResumeRecord.self, from: recordData) else { return .skip }
        guard let endsAt = record.endsAt else {
            return .resume(durationSeconds: nil, keepDisplayAwake: record.keepDisplayAwake)
        }
        let remaining = endsAt.timeIntervalSince(now)
        guard remaining.isFinite, remaining >= minimumRemainingSeconds,
              remaining <= SleepController.maximumDurationSeconds else { return .skip }
        return .resume(durationSeconds: remaining, keepDisplayAwake: record.keepDisplayAwake)
    }

    public static func isEnabled(in defaults: UserDefaults) -> Bool { defaults.bool(forKey: enabledKey) }

    /// Records the running manual session; nil (stopped by the user) removes the record.
    public static func store(_ session: AwakeSession?, in defaults: UserDefaults) {
        guard let session, session.active, let data = try? JSONEncoder().encode(AwakeResumeRecord(session: session)) else {
            defaults.removeObject(forKey: recordKey)
            return
        }
        defaults.set(data, forKey: recordKey)
    }

    public static func decision(from defaults: UserDefaults, now: Date = Date()) -> Decision {
        decide(recordData: defaults.data(forKey: recordKey), now: now, enabled: isEnabled(in: defaults))
    }
}
