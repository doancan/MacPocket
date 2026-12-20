import Foundation
import MacPocketCore

/// Answers brew with small inline JSON and records what would have run; nothing runs brew on this Mac.
package final class ScriptedBrew: HomebrewRunning, @unchecked Sendable {
    // Guarded by `lock`.
    private let lock = NSLock()
    private var recordedReads: [[String]] = []
    private var recordedChanges: [[String]] = []
    private var recordedEnvironments: [[String: String]] = []
    private var held: CheckedContinuation<Void, Never>?
    private var holding = false
    package var dependents = ""
    /// Replaces a read's answer, by its first argument (`info --installed` is "info-installed").
    private var replacedOutputs: [String: String] = [:]
    /// Reads whose first argument is listed wait here, in order, until the test releases them.
    private var heldReadNames: Set<String> = []
    private var heldReads: [CheckedContinuation<Void, Never>] = []
    package var changeReplies: [BoundedProcess.Result] = []
    /// Plays sudo with `-A`: called with the change's environment when set; a nil answer fails the step as sudo does.
    package var sudo: (@Sendable ([String: String]) async -> String?)?

    package static let info = """
    {"formulae":[
      {"name":"node","full_name":"node","desc":"JavaScript runtime","homepage":"https://nodejs.org/","versions":{"stable":"26.16.0"},
       "installed":[{"version":"26.15.0","installed_on_request":true,"runtime_dependencies":[{"full_name":"abseil"}]}],
       "linked_keg":"26.15.0","pinned":false,"outdated":true},
      {"name":"abseil","full_name":"abseil","desc":"C++ Common Libraries","versions":{"stable":"1"},
       "installed":[{"version":"1","installed_on_request":false,"runtime_dependencies":[]}],"linked_keg":"1","pinned":false,"outdated":false}],
     "casks":[{"token":"example-editor","tap":"owner/tools","name":["Example Editor"],"version":"3.3.0",
               "installed":"3.2.1","outdated":true,"artifacts":[{"app":["Example Editor.app"]}]}]}
    """
    package static let lookup = """
    {"formulae":[{"name":"wget","full_name":"wget","desc":"Internet file retriever","homepage":"https://www.gnu.org/software/wget/",
      "versions":{"stable":"1.25.0"},"installed":[],"dependencies":["libidn2","openssl@3"],"pinned":false,"outdated":false}],"casks":[]}
    """
    package static let outdated = """
    {"formulae":[{"name":"node","installed_versions":["26.15.0"],"current_version":"26.16.0","pinned":false}],
     "casks":[{"name":"example-editor","installed_versions":["3.2.1"],"current_version":"3.3.0"}]}
    """
    package static let services = #"[{"name":"postgresql@18","status":"started","user":"me","file":"/x.plist","exit_code":0}]"#

    package init() {}

    package var reads: [[String]] { lock.withLock { recordedReads } }
    package var changes: [[String]] { lock.withLock { recordedChanges } }
    package var environments: [[String: String]] { lock.withLock { recordedEnvironments } }

    package func replaceOutput(of name: String, with output: String) { lock.withLock { replacedOutputs[name] = output } }
    package func holdReads(_ name: String) { lock.withLock { _ = heldReadNames.insert(name) } }
    package var heldReadCount: Int { lock.withLock { heldReads.count } }
    /// Lets the held read at `index` go on; the others keep waiting.
    package func releaseRead(at index: Int) {
        let continuation = lock.withLock { heldReads.remove(at: index) }
        continuation.resume()
    }
    package func stopHoldingReads() {
        let waiting = lock.withLock {
            heldReadNames = []
            defer { heldReads = [] }
            return heldReads
        }
        waiting.forEach { $0.resume() }
    }

    package func hold() { lock.withLock { holding = true } }
    package var isHolding: Bool { lock.withLock { held != nil } }
    package func release() {
        let continuation = lock.withLock {
            holding = false
            defer { held = nil }
            return held
        }
        continuation?.resume()
    }

    /// Like a real process, a read started from a cancelled task is stopped at once.
    package func read(_ arguments: [String], timeout: TimeInterval) async throws(HomebrewCommandError) -> BoundedProcess.Result {
        if Task.isCancelled { throw .cancelled }
        lock.withLock { recordedReads.append(arguments) }
        if arguments.first == "search", arguments.last == "nomatch" {
            return .init(status: 1, output: "", errorOutput: "Error: No formulae or casks found for \"nomatch\".\n")
        }
        let name = arguments.first == "info" && arguments.contains("--installed") ? "info-installed" : (arguments.first ?? "")
        let replaced = lock.withLock { replacedOutputs[name] }
        if lock.withLock({ heldReadNames.contains(name) }) {
            await withCheckedContinuation { continuation in lock.withLock { heldReads.append(continuation) } }
            // A process stopped while it ran gives no answer.
            if Task.isCancelled { throw .cancelled }
        }
        let output: String = if let replaced { replaced } else { switch arguments.first {
        case "info": arguments.contains("--installed") ? Self.info : Self.lookup
        case "search": arguments.contains("--formula") ? "node\nnode@22\n" : "example-editor\n"
        case "config": "HOMEBREW_VERSION: 7.0.21\nHOMEBREW_PREFIX: /opt/homebrew\nCLT: 26.0.0.0.1.1700000000\nmacOS: 26.2-arm64\n"
        case "analytics": "InfluxDB analytics are enabled.\n"
        case "tap": "owner/tools\n"
        case "bundle": "brew \"node\"\n"
        case "outdated": Self.outdated
        case "formulae": "abseil\nnode\nwget\n"
        case "casks": "example-desktop\nexample-editor\n"
        case "services": Self.services
        case "--version": "Homebrew 7.0.21\n"
        case "--prefix", "--repository": "/opt/homebrew\n"
        case "--cache": "/tmp/brew-cache\n"
        case "uses": lock.withLock { dependents }
        case "doctor": "Warning: one\nsomething\n"
        case "cleanup": "Would remove: /opt/homebrew/Cellar/node/26.14.0 (2,410 files, 98.2MB)\n==> This operation would free approximately 98.2MB of disk space.\n"
        default: ""
        } }
        return .init(status: arguments.first == "doctor" ? 1 : 0, output: output, errorOutput: "")
    }

    package func change(_ arguments: [String], timeout: TimeInterval, environment: [String: String],
                onOutput: @escaping @Sendable (String) -> Void) async throws(HomebrewCommandError) -> BoundedProcess.Result {
        lock.withLock {
            recordedChanges.append(arguments)
            recordedEnvironments.append(environment)
        }
        if let sudo = lock.withLock({ self.sudo }), await sudo(environment) == nil {
            return .init(status: 1, output: "sudo: no password was provided\nsudo: a password is required\n", errorOutput: "")
        }
        if lock.withLock({ holding }) {
            await withCheckedContinuation { continuation in lock.withLock { held = continuation } }
        }
        if Task.isCancelled { throw .cancelled }
        onOutput("==> working\n")
        return lock.withLock { changeReplies.isEmpty ? .init(status: 0, output: "", errorOutput: "") : changeReplies.removeFirst() }
    }
}
