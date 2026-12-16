import AppKit
import MacPocketCore

/// MacPocket's executable started by sudo as its password helper (`HomebrewAskpass`): it asks the running app, prints
/// the answer for sudo and exits. It never goes on to start the app, whatever it was given.
enum HomebrewAskpassEntry {
    static func runIfRequested() {
        let environment = ProcessInfo.processInfo.environment
        guard let request = HomebrewAskpass.request(arguments: CommandLine.arguments, environment: environment) else {
            // Named as sudo's helper without a run: answer nothing rather than start the app for sudo to wait on.
            if let helper = environment[HomebrewAskpass.helperVariable], helper == Bundle.main.executablePath { exit(1) }
            return
        }
        let port = HomebrewAskpass.portName(bundleIdentifier: Bundle.main.bundleIdentifier ?? PocketIdentity.releaseBundleIdentifier)
        guard let password = try? HomebrewAskpass.send(request, portName: port) else { exit(1) }
        FileHandle.standardOutput.write(Data((password + "\n").utf8))
        exit(0)
    }
}

/// Asks for the administrator password when a brew step the person started runs sudo. Only runs begun here are
/// answered, only while they run, and the password is handed to sudo and not kept.
@MainActor
final class HomebrewPasswordPrompter {
    /// Nil outside the app bundle (tests, `swift run`): there is no helper for sudo to start.
    static let shared: HomebrewPasswordPrompter? = {
        guard Bundle.main.bundleURL.pathExtension == "app", let helper = Bundle.main.executablePath else { return nil }
        return HomebrewPasswordPrompter(helper: helper, portName: HomebrewAskpass.portName(bundleIdentifier: Bundle.main.bundleIdentifier ?? PocketIdentity.releaseBundleIdentifier),
                                        ask: HomebrewPasswordPrompter.askWithAlert)
    }()

    /// What the prompt shows and whether it is asking again.
    struct Question: Equatable {
        let title: String
        let again: Bool
    }

    private struct ActiveRun {
        let title: String
        let output: @MainActor () -> String
        var outputMark: Int
        var prompts = 0
        var cancelled = false
    }

    private let helper: String
    private let portName: String
    private let ask: @MainActor (Question) async -> String?
    private var listener: HomebrewAskpassListener?
    private var runs: [String: ActiveRun] = [:]

    init(helper: String, portName: String, ask: @escaping @MainActor (Question) async -> String?) {
        self.helper = helper
        self.portName = portName
        self.ask = ask
    }

    /// Starts answering for one run and returns what brew's environment needs; nil when the helper cannot be
    /// reached, and the step then ends as one that needs a password. `output` is the run's log, read to tell a
    /// rejected password from a second step that asks.
    func begin(title: String, output: @escaping @MainActor () -> String) -> (run: String, environment: [String: String])? {
        guard listen() else { return nil }
        let run = HomebrewAskpass.newRun()
        runs[run] = ActiveRun(title: title, output: output, outputMark: output().utf8.count)
        return (run, HomebrewAskpass.environment(helper: helper, run: run))
    }

    /// Stops answering for the run; true when the person cancelled a prompt during it.
    @discardableResult
    func end(_ run: String) -> Bool {
        runs.removeValue(forKey: run)?.cancelled ?? false
    }

    /// The answer for one helper request: nil for a run that is not running, and after a cancel in the same run
    /// (sudo asks up to three times; one Cancel is the person's answer to all of them).
    func answer(_ request: HomebrewAskpass.Request) async -> String? {
        guard var active = runs[request.run], !active.cancelled else { return nil }
        let text = active.output()
        let since = text.utf8.count >= active.outputMark ? String(decoding: text.utf8.dropFirst(active.outputMark), as: UTF8.self) : text
        let question = Question(title: active.title, again: active.prompts > 0 && since.contains("Sorry, try again"))
        active.prompts += 1
        runs[request.run] = active
        let password = await ask(question)
        // The run may have ended while the prompt was open.
        guard var current = runs[request.run] else { return nil }
        current.outputMark = current.output().utf8.count
        if password == nil { current.cancelled = true }
        runs[request.run] = current
        return password
    }

    private func listen() -> Bool {
        if listener != nil { return true }
        listener = try? HomebrewAskpassListener(portName: portName) { [weak self] request in
            await self?.answer(request)
        }
        return listener != nil
    }

    /// A standard alert with a secure field and the app's icon. The field is cleared as soon as its value is read.
    static func askWithAlert(_ question: Question) async -> String? {
        let alert = NSAlert()
        alert.messageText = question.again ? String(localized: "Parola kabul edilmedi") : String(localized: "Yönetici parolası gerekiyor")
        alert.informativeText = String(localized: "“\(question.title)” adımı için Homebrew yönetici izni istiyor. Parola yalnız bu adım için sudo’ya verilir; MacPocket onu saklamaz.")
        alert.addButton(withTitle: String(localized: "Tamam"))
        alert.addButton(withTitle: String(localized: "Vazgeç")).keyEquivalent = "\u{1b}"
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 22))
        field.placeholderString = String(localized: "Parola")
        field.setAccessibilityLabel(String(localized: "Yönetici parolası"))
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        NSApp.activate()
        let response = alert.runModal()
        let password = field.stringValue
        field.stringValue = ""
        guard response == .alertFirstButtonReturn, !password.isEmpty else { return nil }
        return password
    }
}
