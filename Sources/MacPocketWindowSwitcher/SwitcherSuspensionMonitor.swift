import MacPocketCore

/// Decides whether the application in front suspends the switcher's shortcuts through an exception rule:
/// always, or only while its window is full screen. Only a matching full-screen rule samples the foreground
/// window (every 250 ms); an unknown full-screen state leaves the keys available.
@MainActor
final class SwitcherSuspensionMonitor {
    private struct ConditionalContext: Equatable {
        let application: SwitcherForegroundApplication
        let rules: [SwitcherExceptionRule]
    }

    private let foregroundApplication: @MainActor () -> SwitcherForegroundApplication?
    private let fullscreenReader: @Sendable (SwitcherForegroundApplication) async -> Bool?
    private var conditionalContext: ConditionalContext?
    private var conditionalTask: Task<Void, Never>?
    private var conditionalFullscreen: Bool?

    init(foregroundApplication: @escaping @MainActor () -> SwitcherForegroundApplication?,
         fullscreenReader: @escaping @Sendable (SwitcherForegroundApplication) async -> Bool?) {
        self.foregroundApplication = foregroundApplication
        self.fullscreenReader = fullscreenReader
    }

    var isSampling: Bool { conditionalTask != nil }

    /// The name of the application in front when its rules disable the shortcuts, nil otherwise. Starts or stops
    /// full-screen sampling to match those rules; `reevaluate` runs when a sample changes the answer or the
    /// application in front changed under the sampling.
    func suspendingApplication(rules allRules: [SwitcherExceptionRule], mayObserveFullscreen: Bool,
                               reevaluate: @escaping @MainActor () -> Void) -> String? {
        guard let application = foregroundApplication() else {
            cancel()
            return nil
        }
        let rules = allRules.filter { $0.matches(bundleIdentifier: application.bundleIdentifier, applicationPath: application.applicationPath) }
        let always = rules.contains { $0.shortcuts == .alwaysDisable }
        let conditional = rules.filter { $0.shortcuts == .fullscreen }
        if always || conditional.isEmpty || !mayObserveFullscreen {
            cancel()
        } else {
            let context = ConditionalContext(application: application, rules: conditional)
            if context != conditionalContext {
                cancel()
                conditionalContext = context
                conditionalTask = Task { [weak self, fullscreenReader] in
                    while !Task.isCancelled {
                        let sample = await fullscreenReader(application)
                        guard !Task.isCancelled, self?.accept(sample, context: context, reevaluate: reevaluate) == true else { return }
                        try? await Task.sleep(for: .milliseconds(250))
                    }
                }
            }
        }
        let disabled = rules.contains { $0.disablesShortcuts(bundleIdentifier: application.bundleIdentifier, applicationPath: application.applicationPath, fullscreen: conditionalFullscreen) }
        return disabled ? (application.name ?? application.bundleIdentifier ?? String(localized: "Uygulama")) : nil
    }

    func cancel() {
        conditionalTask?.cancel()
        conditionalTask = nil
        conditionalContext = nil
        conditionalFullscreen = nil
    }

    /// Whether sampling continues for `context`.
    private func accept(_ fullscreen: Bool?, context: ConditionalContext, reevaluate: @MainActor () -> Void) -> Bool {
        guard conditionalContext == context else { return false }
        guard foregroundApplication() == context.application else {
            reevaluate()
            return false
        }
        if conditionalFullscreen != fullscreen {
            conditionalFullscreen = fullscreen
            reevaluate()
        }
        return conditionalContext == context
    }
}
