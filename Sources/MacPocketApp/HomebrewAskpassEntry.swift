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
