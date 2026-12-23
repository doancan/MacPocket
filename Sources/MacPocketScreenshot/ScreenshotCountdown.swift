import Foundation

/// The seconds of a delayed capture, counted down one at a time.
enum ScreenshotCountdown {
    /// Reports `seconds`, `seconds - 1` … 1, a second apart. False when it was cancelled before it reached zero.
    /// `sleep` is the clock: tests pass one that returns at once.
    @MainActor
    static func run(seconds: Int, tick: (Int) -> Void,
                    sleep: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) async -> Bool {
        for remaining in stride(from: seconds, to: 0, by: -1) {
            tick(remaining)
            do { try await sleep(.seconds(1)) } catch { return false }
        }
        return true
    }

    /// VoiceOver hears the start and the last three seconds, not every second: a spoken tick per second would talk
    /// over the menu being prepared.
    static func announces(remaining: Int, of seconds: Int) -> Bool { remaining == seconds || remaining <= 3 }

    /// Esc cancels only where the keystroke reaches MacPocket: while it is in front, or when macOS lets it listen to
    /// keys in other apps (Input Monitoring). Otherwise only the click works.
    static func escapeCancels(appIsActive: Bool, listensToOtherApps: Bool) -> Bool { appIsActive || listensToOtherApps }
}
