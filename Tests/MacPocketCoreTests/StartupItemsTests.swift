import XCTest
@testable import MacPocketCore

final class StartupItemsTests: StorageFixtureCase {
    private struct FixedStatus: LegacyPlistStatusReading {
        var statuses: [String: LoginItemStatus] = [:]
        func status(ofLegacyPlist url: URL) -> LoginItemStatus { statuses[url.path] ?? .notFound }
    }

    private func plist(_ entries: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: entries, format: .xml, options: 0)
    }

    private func context(user: [String: Bool] = [:], system: [String: Bool] = [:], statuses: [String: LoginItemStatus] = [:],
                         applications: [InstalledApplication] = []) -> StartupItems.Context {
        StartupItems.Context(overrides: LaunchdOverrides(user: user, system: system), status: FixedStatus(statuses: statuses),
                             owners: StartupOwnerResolver(applications: applications))
    }

    private func parse(_ entries: [String: Any], path: String = "/x.plist", scope: StartupScope = .userAgent,
                       context: StartupItems.Context? = nil) throws -> StartupItem {
        try StartupItems.parse(try plist(entries), url: URL(fileURLWithPath: path), scope: scope, context: context ?? self.context())
    }

    private func application(_ name: String, _ bundleID: String, at path: String) -> InstalledApplication {
        InstalledApplication(url: URL(fileURLWithPath: path), name: name, bundleID: bundleID, version: "1", build: "1", channel: .unknown,
                             identity: FileIdentity(device: 1, inode: 1, size: 0, modifiedSeconds: 0, modifiedNanoseconds: 0, mode: 0, links: 1),
                             sipProtected: false)
    }

    // MARK: Parsing

    func testParsesProgramArgumentsAndFlags() throws {
        let item = try parse(["Label": "com.example.sync", "ProgramArguments": ["/Applications/Sync Tool.app/Contents/MacOS/sync", "--quiet"],
                              "RunAtLoad": true, "KeepAlive": ["SuccessfulExit": false]])
        XCTAssertEqual(item.label, "com.example.sync")
        XCTAssertEqual(item.program, "/Applications/Sync Tool.app/Contents/MacOS/sync")
        XCTAssertEqual(item.owner, StartupOwner(name: "Sync Tool", bundleURL: URL(fileURLWithPath: "/Applications/Sync Tool.app", isDirectory: true)))
        XCTAssertTrue(item.runsAtLoad)
        XCTAssertTrue(item.keepsAlive, "A KeepAlive dictionary also keeps the job running")
        XCTAssertEqual(item.kind, .direct)
        XCTAssertEqual(item.state, .enabled)
        XCTAssertNil(item.script)
    }

    func testProgramKeyAndDefaultsWhenFlagsAreMissing() throws {
        let item = try parse(["Label": "org.tool.helper", "Program": "/usr/local/bin/helper"])
        XCTAssertEqual(item.program, "/usr/local/bin/helper")
        XCTAssertNil(item.owner)
        XCTAssertFalse(item.runsAtLoad)
        XCTAssertFalse(item.keepsAlive)
    }

    func testClassesFollowScopeAndOwner() throws {
        XCTAssertEqual(try parse(["Label": "com.example.a"], scope: .userAgent).kind, .direct)
        XCTAssertEqual(try parse(["Label": "com.example.a"], scope: .globalAgent).kind, .systemManaged, "Needs an administrator")
        XCTAssertEqual(try parse(["Label": "com.example.a"], scope: .globalDaemon).kind, .systemManaged)
        XCTAssertEqual(try parse(["Label": "com.apple.something"], scope: .userAgent).kind, .readOnly,
                       "Apple's items are never offered for change")
    }

    func testRejectsUnreadablePlistsWithTheReason() throws {
        let url = URL(fileURLWithPath: "/x.plist")
        XCTAssertThrowsError(try StartupItems.parse(Data("not a plist".utf8), url: url, scope: .userAgent, context: context())) {
            XCTAssertEqual($0 as? StartupFileProblem, .malformed)
        }
        XCTAssertThrowsError(try StartupItems.parse(Data(), url: url, scope: .userAgent, context: context())) {
            XCTAssertEqual($0 as? StartupFileProblem, .malformed, "An empty file is not a property list")
        }
        XCTAssertThrowsError(try parse([:])) { XCTAssertEqual($0 as? StartupFileProblem, .missingLabel, "An empty dictionary") }
        XCTAssertThrowsError(try parse(["Program": "/bin/true"])) { XCTAssertEqual($0 as? StartupFileProblem, .missingLabel) }
        XCTAssertThrowsError(try parse(["Label": ""])) { XCTAssertEqual($0 as? StartupFileProblem, .missingLabel) }
    }

    // MARK: State

    func testDisabledByLaunchctlOrByThePlist() throws {
        XCTAssertEqual(try parse(["Label": "a.b"], context: context(user: ["a.b": true])).state, .disabled)
        XCTAssertEqual(try parse(["Label": "a.b", "Disabled": true]).state, .disabled)
        XCTAssertEqual(try parse(["Label": "a.b", "Disabled": true], context: context(user: ["a.b": false])).state, .enabled,
                       "launchctl's override wins over the plist's Disabled key")
    }

    func testDaemonsUseTheSystemDomainAndAgentsTheUserDomain() throws {
        let systemOff = context(system: ["org.vpn.helper": true])
        XCTAssertEqual(try parse(["Label": "org.vpn.helper"], scope: .globalDaemon, context: systemOff).state, .disabled,
                       "A daemon disabled system-wide does not load")
        XCTAssertEqual(try parse(["Label": "org.vpn.helper"], scope: .globalAgent, context: systemOff).state, .enabled,
                       "Global agents load into each user's domain; the system list does not apply to them")
        let userOff = context(user: ["org.vpn.helper": true])
        XCTAssertEqual(try parse(["Label": "org.vpn.helper"], scope: .globalDaemon, context: userOff).state, .enabled,
                       "The user's list does not apply to daemons")
        XCTAssertEqual(try parse(["Label": "org.vpn.helper"], scope: .globalAgent, context: userOff).state, .disabled)
    }

    func testBackgroundItemApprovalFromLoginItems() throws {
        let path = "/u/LaunchAgents/com.example.sync.plist"
        XCTAssertEqual(try parse(["Label": "com.example.sync"], path: path, context: context(statuses: [path: .requiresApproval])).state,
                       .notAllowed, "Switched off under Login Items › Allow in the Background")
        XCTAssertEqual(try parse(["Label": "com.example.sync"], path: path, context: context(user: ["com.example.sync": true],
                                                                                            statuses: [path: .enabled])).state,
                       .disabled, "launchctl's disable still stops the job")
        for noInformation in [LoginItemStatus.notFound, .notRegistered, .unknown] {
            XCTAssertEqual(try parse(["Label": "com.example.sync"], path: path, context: context(statuses: [path: noInformation])).state,
                           .enabled, "\(noInformation) carries no state")
        }
    }

    func testParsesLaunchctlOverrides() {
        let output = """
        disabled services = {
        \t"com.example.off" => disabled
        \t"com.example.on" => enabled
        \t"com.example.also-off" => true
        \t"com.example.also-on" => false
        }
        """
        XCTAssertEqual(StartupItems.parseOverrides(output), ["com.example.off": true, "com.example.on": false,
                                                             "com.example.also-off": true, "com.example.also-on": false])
        XCTAssertTrue(StartupItems.parseOverrides("").isEmpty)
    }

    // MARK: Owner

    func testOwnerFromAssociatedBundleIdentifierThenProgramThenLabel() throws {
        let docker = application("Docker", "com.docker.docker", at: "/Applications/Docker.app")
        let chrome = application("Google Chrome", "com.google.Chrome", at: "/Applications/Google Chrome.app")
        let owners = context(applications: [docker, chrome])
        XCTAssertEqual(try parse(["Label": "x.y", "AssociatedBundleIdentifiers": ["com.google.Chrome"],
                                  "Program": "/Library/Helpers/updater"], context: owners).owner,
                       StartupOwner(name: "Google Chrome", bundleURL: chrome.url), "The plist names the app it belongs to")
        XCTAssertEqual(try parse(["Label": "x.y", "Program": "/Applications/Docker.app/Contents/Library/LoginItems/DockerHelper.app/Contents/MacOS/h"],
                                 context: owners).owner,
                       StartupOwner(name: "Docker", bundleURL: docker.url), "The outermost app bundle, by its installed name")
        XCTAssertEqual(try parse(["Label": "com.docker.docker.helper", "Program": "/usr/local/bin/h"], context: owners).owner,
                       StartupOwner(name: "Docker", bundleURL: docker.url), "A helper named after an installed app")
        XCTAssertEqual(try parse(["Label": "COM.DOCKER.DOCKER"], context: owners).owner?.name, "Docker", "Bundle IDs ignore case")
        XCTAssertNil(try parse(["Label": "com.docker.other"], context: owners).owner, "Sharing only the vendor is not ownership")
        XCTAssertEqual(try parse(["Label": "x.y", "AssociatedBundleIdentifiers": ["com.missing.app"],
                                  "ProgramArguments": ["/Users/u/Library/Updater/Current/Updater.app/Contents/MacOS/Updater"]],
                                 context: owners).owner,
                       StartupOwner(name: "Updater", bundleURL: URL(fileURLWithPath: "/Users/u/Library/Updater/Current/Updater.app", isDirectory: true)),
                       "An app bundle that is not in the inventory still names the job")
    }

    func testScriptBehindAnInterpreter() throws {
        XCTAssertEqual(try parse(["Label": "a.b", "ProgramArguments": ["/bin/zsh", "/Users/u/wakewatch/wakewatch.sh"]]).script,
                       "/Users/u/wakewatch/wakewatch.sh")
        XCTAssertEqual(try parse(["Label": "a.b", "ProgramArguments": ["/usr/bin/env", "python3", "/opt/job.py"]]).script, "/opt/job.py")
        XCTAssertNil(try parse(["Label": "a.b", "ProgramArguments": ["/usr/bin/perl", "-I", "/opt/lib", "/opt/x.pl"]]).script,
                     "An option's value (-I dir) is not the script")
        XCTAssertNil(try parse(["Label": "a.b", "ProgramArguments": ["/usr/local/bin/node", "--require", "/opt/m.js", "/opt/y.js"]]).script)
        XCTAssertNil(try parse(["Label": "a.b", "ProgramArguments": ["/usr/bin/env", "python3", "-u", "/opt/job.py"]]).script)
        XCTAssertNil(try parse(["Label": "a.b", "ProgramArguments": ["/bin/sh", "-c", "echo hi"]]).script, "An inline command is no file")
        XCTAssertNil(try parse(["Label": "a.b", "ProgramArguments": ["/usr/local/bin/tool", "/etc/tool.conf"]]).script)
        XCTAssertNil(try parse(["Label": "a.b", "ProgramArguments": ["/bin/zsh", "-lc", "/usr/local/bin/foo --bar"]]).script,
                     "A login shell running an inline command (-lc) has no script file")
        XCTAssertNil(try parse(["Label": "a.b", "ProgramArguments": ["/usr/bin/python3", "-m", "http.server"]]).script)
        XCTAssertEqual(try parse(["Label": "a.b", "ProgramArguments": ["/usr/bin/python3", "/opt/job.py", "--out", "/Users/u/new.log"]]).script,
                       "/opt/job.py", "Arguments after the script are the script's own")
        XCTAssertNil(try parse(["Label": "a.b", "ProgramArguments": ["/bin/sh", "job.sh"]]).script, "A relative script is not checked")
    }

    // MARK: Scanning

    func testScanReadsEveryFolderSortsDirectItemsFirstAndKeepsUnreadableFiles() throws {
        let user = try directory(try fixture().appendingPathComponent("user"))
        let global = try directory(try fixture().appendingPathComponent("global"))
        try plist(["Label": "com.zeta.agent"]).write(to: user.appendingPathComponent("com.zeta.agent.plist"))
        try plist(["Label": "com.alpha.daemon"]).write(to: global.appendingPathComponent("com.alpha.daemon.plist"))
        try Data("junk".utf8).write(to: user.appendingPathComponent("broken.plist"))
        try plist([:]).write(to: user.appendingPathComponent("com.google.keystone.agent.plist"))
        let locked = global.appendingPathComponent("root-only.plist")
        try plist(["Label": "root.only"]).write(to: locked)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path) }
        try Data("x".utf8).write(to: user.appendingPathComponent("readme.txt"))

        let result = StartupItems.scan(directories: [(user, .userAgent), (global, .globalDaemon)], context: context())
        XCTAssertEqual(result.items.map(\.label), ["com.zeta.agent", "com.alpha.daemon"], "Direct before system-managed, then by name")
        XCTAssertEqual(result.unreadable.map(\.url.lastPathComponent), ["broken.plist", "com.google.keystone.agent.plist", "root-only.plist"])
        XCTAssertEqual(result.unreadable.map(\.problem), [.malformed, .missingLabel, .unreadable])
        XCTAssertEqual(result.unreadable.map(\.scope), [.userAgent, .userAgent, .globalDaemon])
        let missing = StartupItems.scan(directories: [(user.appendingPathComponent("missing"), .userAgent)], context: context())
        XCTAssertEqual(missing.items, [])
        XCTAssertEqual(missing.unreadable, [])
    }

    func testSortsByTheNameShown() throws {
        let user = try directory(try fixture().appendingPathComponent("user"))
        try plist(["Label": "com.zulu.agent", "Program": "/Applications/Alpha.app/Contents/MacOS/a"])
            .write(to: user.appendingPathComponent("1.plist"))
        try plist(["Label": "com.beta.agent"]).write(to: user.appendingPathComponent("2.plist"))
        let result = StartupItems.scan(directories: [(user, .userAgent)], context: context())
        XCTAssertEqual(result.items.map(\.label), ["com.zulu.agent", "com.beta.agent"], "Alpha (the owner) before com.beta.agent")
    }

    // MARK: Loading

    func testLoadReadsBothLaunchdDomains() async throws {
        let home = try fixture()
        let agents = try directory(home.appendingPathComponent("Library/LaunchAgents"))
        try plist(["Label": "com.example.agent"]).write(to: agents.appendingPathComponent("com.example.agent.plist"))
        let calls = CallLog()
        let snapshot = await StartupItems.load(home: home, uid: 501, directories: [(agents, .userAgent)], execute: { path, arguments, _ in
            await calls.append([path] + arguments)
            let output = arguments.last == "gui/501" ? "\"com.example.agent\" => disabled" : ""
            return BoundedProcess.Result(status: 0, output: output, errorOutput: "")
        }, status: FixedStatus(), applications: { [] })
        let recorded = await calls.entries
        XCTAssertEqual(Set(recorded), [["/bin/launchctl", "print-disabled", "gui/501"], ["/bin/launchctl", "print-disabled", "system"]])
        XCTAssertTrue(snapshot.stateKnown)
        XCTAssertEqual(snapshot.items.map(\.state), [.disabled])
    }

    func testLoadReportsUnknownStateWhenADomainCannotBeRead() async throws {
        let home = try fixture()
        let snapshot = await StartupItems.load(home: home, uid: 501, directories: [], execute: { _, arguments, _ in
            if arguments.last == "system" { throw BoundedProcess.Failure.timedOut }
            return BoundedProcess.Result(status: 0, output: "", errorOutput: "")
        }, status: FixedStatus(), applications: { [] })
        XCTAssertFalse(snapshot.stateKnown)
        let failing = await StartupItems.load(home: home, uid: 501, directories: [], execute: { _, _, _ in
            BoundedProcess.Result(status: 113, output: "", errorOutput: "Bad request")
        }, status: FixedStatus(), applications: { [] })
        XCTAssertFalse(failing.stateKnown)
    }
}

private actor CallLog {
    private(set) var entries: [[String]] = []
    func append(_ entry: [String]) { entries.append(entry) }
}
