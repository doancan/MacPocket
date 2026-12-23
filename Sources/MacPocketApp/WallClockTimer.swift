import AppKit

/// Calls `tick` whenever the wall clock reaches a whole minute, or a whole second.
///
/// A run loop timer stands still while the Mac sleeps and doesn't follow a changed system clock, so a repeating one
/// shows the old time after a wake and turns the minute late from then on. Each tick therefore plans the next one from
/// the clock, and a wake or a clock change ticks at once and plans anew.
@MainActor
final class WallClockTimer {
    let showsSeconds: Bool
    private var interval: TimeInterval { showsSeconds ? 1 : 60 }
    private let now: @MainActor () -> Date
    private let tick: @MainActor () -> Void
    private var timer: Timer?
    private var observers: [(center: NotificationCenter, token: any NSObjectProtocol)] = []

    init(showsSeconds: Bool, now: @escaping @MainActor () -> Date = { Date() }, tick: @escaping @MainActor () -> Void) {
        self.showsSeconds = showsSeconds
        self.now = now
        self.tick = tick
        for (center, name) in [(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification),
                               (NotificationCenter.default, .NSSystemClockDidChange)] {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.fire() }
            }))
        }
        schedule()
    }

    isolated deinit { stop() }

    /// How long until the next whole minute or second.
    var delay: TimeInterval? { timer?.fireDate.timeIntervalSinceNow }

    func stop() {
        timer?.invalidate()
        timer = nil
        for observer in observers { observer.center.removeObserver(observer.token) }
        observers = []
    }

    private func fire() {
        tick()
        schedule()
    }

    private func schedule() {
        timer?.invalidate()
        let time = now().timeIntervalSinceReferenceDate
        let timer = Timer(timeInterval: interval - time.truncatingRemainder(dividingBy: interval), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.fire() }
        }
        timer.tolerance = showsSeconds ? 0.05 : 0.5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
