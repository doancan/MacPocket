import XCTest
@testable import MacPocketCore

final class StartupItemCoverageTests: StorageFixtureCase {
    private struct NoStatus: LegacyPlistStatusReading {
        func status(ofLegacyPlist url: URL) -> LoginItemStatus { .notFound }
    }

    private func plist(_ entries: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: entries, format: .xml, options: 0)
    }

    private func application(at url: URL, name: String, id: String, builtIn: Bool = false) throws -> InstalledApplication {
        try FileManager.default.createDirectory(at: url.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        return InstalledApplication(url: url, name: name, bundleID: id, version: "1", build: "1", channel: builtIn ? .system : .unknown,
                                    identity: try FileIdentity.read(url), sipProtected: false)
    }

    private func loginItem(in app: URL, name: String, id: String) throws {
        let helper = app.appendingPathComponent("Contents/Library/LoginItems/\(name).app/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: helper.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        try plist(["CFBundleIdentifier": id, "CFBundleExecutable": name]).write(to: helper.appendingPathComponent("Info.plist"))
        try Data().write(to: helper.appendingPathComponent("MacOS/\(name)"))
    }

    private func job(in app: URL, folder: String, _ entries: [String: Any], file: String) throws {
        let directory = try directory(app.appendingPathComponent("Contents/Library/\(folder)"))
        try plist(entries).write(to: directory.appendingPathComponent(file))
    }

    // MARK: Bundled items

    func testFindsLoginItemsAndBundledJobsOfInstalledApps() throws {
        let root = try fixture()
        let docker = try application(at: root.appendingPathComponent("Docker.app"), name: "Docker", id: "com.docker.docker")
        try loginItem(in: docker.url, name: "DockerHelper", id: "com.docker.helper")
        let gemini = try application(at: root.appendingPathComponent("Gemini.app"), name: "Gemini", id: "com.google.GeminiMacOS")
        try job(in: gemini.url, folder: "LaunchDaemons", ["Label": "com.google.gemini.backupmanager",
                                                          "BundleProgram": "Contents/XPCServices/backup.xpc/Contents/MacOS/backup",
                                                          "KeepAlive": ["Crashed": true]], file: "com.google.gemini.backupmanager.plist")
        try job(in: gemini.url, folder: "LaunchAgents", [:], file: "empty.plist")
        let chess = try application(at: root.appendingPathComponent("Chess.app"), name: "Chess", id: "com.apple.Chess", builtIn: true)
        try loginItem(in: chess.url, name: "ChessHelper", id: "com.apple.chess.helper")

        let found = StartupItems.bundledCandidates(in: [docker, gemini, chess])
        XCTAssertEqual(found.candidates.map(\.label), ["com.docker.helper", "com.google.gemini.backupmanager"], "Apps that ship with macOS are skipped")
        XCTAssertEqual(found.candidates.map(\.scope), [.appLoginItem, .appDaemon])
        XCTAssertEqual(found.candidates.map(\.owner.name), ["Docker", "Gemini"])
        XCTAssertEqual(found.candidates[0].program, docker.url.path + "/Contents/Library/LoginItems/DockerHelper.app/Contents/MacOS/DockerHelper")
        XCTAssertEqual(found.candidates[1].program, gemini.url.path + "/Contents/XPCServices/backup.xpc/Contents/MacOS/backup",
                       "BundleProgram is relative to the app")
        XCTAssertTrue(found.candidates[1].keepsAlive)
        XCTAssertEqual(found.unreadable.map(\.problem), [.missingLabel])
    }

    func testBundledStateComesFromLaunchd() async throws {
        let root = try fixture()
        let docker = try application(at: root.appendingPathComponent("Docker.app"), name: "Docker", id: "com.docker.docker")
        try loginItem(in: docker.url, name: "DockerHelper", id: "com.docker.helper")
        let gemini = try application(at: root.appendingPathComponent("Gemini.app"), name: "Gemini", id: "com.google.GeminiMacOS")
        try job(in: gemini.url, folder: "LaunchDaemons", ["Label": "com.google.gemini.backupmanager", "BundleProgram": "Contents/MacOS/x"],
                file: "backup.plist")
        try job(in: gemini.url, folder: "LaunchAgents", ["Label": "com.google.gemini.agent", "BundleProgram": "Contents/MacOS/x"],
                file: "agent.plist")
        let calls = CallLog()
        let snapshot = await StartupItems.load(home: root, uid: 501, directories: [], execute: { path, arguments, _ in
            await calls.append(arguments)
            switch arguments {
            case ["print-disabled", "gui/501"]: return .init(status: 0, output: "\"com.google.gemini.agent\" => disabled", errorOutput: "")
            case ["print", "gui/501/com.docker.helper"]: return .init(status: 0, output: "", errorOutput: "")
            default: return .init(status: arguments.first == "print" ? 113 : 0, output: "", errorOutput: "")
            }
        }, status: NoStatus(), applications: { [docker, gemini] })
        let states = Dictionary(uniqueKeysWithValues: snapshot.items.map { ($0.label, $0.state) })
        XCTAssertEqual(states["com.docker.helper"], .enabled, "Registered: launchd knows the label")
        XCTAssertEqual(states["com.google.gemini.backupmanager"], .notLoaded, "Shipped but not registered")
        XCTAssertEqual(states["com.google.gemini.agent"], .disabled)
        let prints = await calls.entries.filter { $0.first == "print" }
        XCTAssertEqual(Set(prints), [["print", "gui/501/com.docker.helper"], ["print", "system/com.google.gemini.backupmanager"],
                                     ["print", "gui/501/com.google.gemini.agent"]], "Daemons are looked up in the system domain")
        XCTAssertTrue(snapshot.items.allSatisfy { $0.kind == .appManaged })
    }

    // MARK: Leftovers

    func testLeftoverWhenTheProgramOrScriptIsGone() throws {
        let root = try fixture()
        let present = root.appendingPathComponent("tool")
        try Data().write(to: present)
        let context = StartupItems.Context(overrides: LaunchdOverrides(), status: NoStatus(), owners: StartupOwnerResolver(applications: []))
        func item(_ entries: [String: Any]) throws -> StartupItem {
            try StartupItems.parse(try plist(entries), url: root.appendingPathComponent("x.plist"), scope: .userAgent, context: context)
        }
        XCTAssertFalse(try item(["Label": "a.b", "Program": present.path]).isLeftover)
        XCTAssertTrue(try item(["Label": "a.b", "Program": root.appendingPathComponent("gone").path]).isLeftover)
        XCTAssertTrue(try item(["Label": "a.b", "ProgramArguments": ["/bin/zsh", root.appendingPathComponent("gone.sh").path]]).isLeftover,
                      "The script an interpreter runs is gone")
        XCTAssertFalse(try item(["Label": "a.b", "ProgramArguments": ["/usr/bin/perl", "-I", root.appendingPathComponent("gone-lib").path,
                                                                      present.path]]).isLeftover,
                       "An option's value is not taken for a missing script")
        XCTAssertFalse(try item(["Label": "a.b", "ProgramArguments": ["tool", "--flag"]]).isLeftover, "A bare name is searched on PATH")
        XCTAssertFalse(try item(["Label": "a.b"]).isLeftover, "No program at all is not a leftover")
    }

    func testOnlyAPathKnownNotToExistIsMissing() throws {
        let root = try fixture()
        let home = try directory(root.appendingPathComponent("home"))
        let present = root.appendingPathComponent("present")
        try Data().write(to: present)
        XCTAssertFalse(StartupItems.pathIsMissing(present.path, home: home))
        XCTAssertTrue(StartupItems.pathIsMissing(root.appendingPathComponent("gone").path, home: home))
        XCTAssertTrue(StartupItems.pathIsMissing(present.appendingPathComponent("below-a-file").path, home: home), "ENOTDIR")
        let locked = try directory(root.appendingPathComponent("locked"))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        XCTAssertFalse(StartupItems.pathIsMissing(locked.appendingPathComponent("tool").path, home: home), "Unreadable is not gone")
        XCTAssertFalse(StartupItems.pathIsMissing(home.appendingPathComponent("Documents/scripts/job.sh").path, home: home),
                       "Privacy-protected folders are not looked into")
        XCTAssertFalse(StartupItems.pathIsMissing("/Volumes/Backup/tool", home: home), "A disk that isn't attached")
        for folder in ["Library/Containers", "Library/Group Containers"] {
            XCTAssertFalse(StartupItems.pathIsMissing(home.appendingPathComponent("\(folder)/com.example.app/Data/tool").path, home: home),
                           "Looking into another app's data could ask for access")
        }
    }

    func testBundledLookupThatTimesOutMakesTheStateUnknown() async throws {
        let root = try fixture()
        let docker = try application(at: root.appendingPathComponent("Docker.app"), name: "Docker", id: "com.docker.docker")
        try loginItem(in: docker.url, name: "DockerHelper", id: "com.docker.helper")
        let snapshot = await StartupItems.load(home: root, uid: 501, directories: [], execute: { _, arguments, _ in
            if arguments.first == "print" { throw BoundedProcess.Failure.timedOut }
            return .init(status: 0, output: "", errorOutput: "")
        }, status: NoStatus(), applications: { [docker] })
        XCTAssertFalse(snapshot.stateKnown)
        XCTAssertEqual(snapshot.items.map(\.state), [.notLoaded])
    }

    // MARK: Actions

    func testMovesTheUsersOwnBrokenFilesToTheTrash() async throws {
        let home = try fixture()
        let agents = try directory(home.appendingPathComponent("Library/LaunchAgents"))
        let broken = agents.appendingPathComponent("com.google.keystone.agent.plist")
        try plist([:]).write(to: broken)
        let trashed = TrashLog()
        let actions = StartupItemActions(home: home, uid: 501, execute: { _, _, _ in
            XCTFail("A broken file has no job to stop")
            return .init(status: 0, output: "", errorOutput: "")
        }, trash: { requests in
            await trashed.append(requests)
            return requests.map { FileTrashResult(source: $0.url, trashURL: URL(fileURLWithPath: "/tmp/t"), error: nil) }
        })
        let mine = UnreadableStartupFile(url: broken, scope: .userAgent, problem: .missingLabel, identity: try FileIdentity.read(broken))
        let global = UnreadableStartupFile(url: URL(fileURLWithPath: "/Library/LaunchDaemons/x.plist"), scope: .globalDaemon, problem: .unreadable)
        XCTAssertTrue(actions.canRemove(mine))
        XCTAssertFalse(actions.canRemove(global))
        try await actions.remove(mine)
        let requests = await trashed.requests
        XCTAssertEqual(requests.map(\.url.lastPathComponent), ["com.google.keystone.agent.plist"])
        XCTAssertNoThrow(try requests.first?.validate())
        do {
            try await actions.remove(global)
            XCTFail("Expected a refusal")
        } catch {
            XCTAssertEqual(error, .notManageable)
        }
    }

    private func userAgent(home: URL, label: String = "com.example.agent", leftover: Bool = false) throws -> StartupItem {
        let agents = try directory(home.appendingPathComponent("Library/LaunchAgents"))
        let url = agents.appendingPathComponent("\(label).plist")
        try plist(["Label": label, "Program": leftover ? "/nonexistent/\(UUID().uuidString)" : "/usr/bin/true"]).write(to: url)
        let context = StartupItems.Context(overrides: LaunchdOverrides(), status: NoStatus(), owners: StartupOwnerResolver(applications: []))
        return try StartupItems.parse(try Data(contentsOf: url), url: url, scope: .userAgent, context: context, identity: try FileIdentity.read(url))
    }

    func testTurnsUserAgentsOnAndOffInTheUserDomain() async throws {
        let home = try fixture()
        let item = try userAgent(home: home)
        let calls = CallLog()
        let actions = StartupItemActions(home: home, uid: 501, execute: { path, arguments, _ in
            await calls.append([path] + arguments)
            return .init(status: arguments.first == "bootstrap" ? 5 : 0, output: "", errorOutput: "already loaded")
        }, trash: { _ in [] })
        try await actions.setEnabled(false, item)
        try await actions.setEnabled(true, item)
        let recorded = await calls.entries
        XCTAssertEqual(recorded, [["/bin/launchctl", "disable", "gui/501/com.example.agent"], ["/bin/launchctl", "bootout", "gui/501/com.example.agent"],
                                  ["/bin/launchctl", "enable", "gui/501/com.example.agent"],
                                  ["/bin/launchctl", "bootstrap", "gui/501", item.plistURL.path]],
                       "A job that is already loaded does not fail the change")
    }

    func testReportsWhenLaunchctlRefuses() async throws {
        let home = try fixture()
        let item = try userAgent(home: home)
        let actions = StartupItemActions(home: home, uid: 501, execute: { _, _, _ in .init(status: 1, output: "", errorOutput: "Operation not permitted\n") },
                                         trash: { _ in [] })
        do {
            try await actions.setEnabled(false, item)
            XCTFail("Expected a failure")
        } catch {
            XCTAssertEqual(error, .commandFailed("Operation not permitted"))
        }
    }

    func testOnlyTheUsersOwnAgentsAreChanged() async throws {
        let home = try fixture()
        let mine = try userAgent(home: home)
        let actions = StartupItemActions(home: home, uid: 501, execute: { _, _, _ in
            XCTFail("No command may run")
            return .init(status: 0, output: "", errorOutput: "")
        }, trash: { _ in [] })
        XCTAssertTrue(actions.canChange(mine))
        func copy(_ item: StartupItem, label: String? = nil, scope: StartupScope? = nil, kind: StartupClass? = nil, url: URL? = nil) -> StartupItem {
            StartupItem(label: label ?? item.label, plistURL: url ?? item.plistURL, scope: scope ?? item.scope, kind: kind ?? item.kind,
                        program: item.program, script: item.script, owner: item.owner, runsAtLoad: item.runsAtLoad, keepsAlive: item.keepsAlive,
                        state: item.state, isLeftover: item.isLeftover)
        }
        let elsewhere = try directory(home.appendingPathComponent("Library/Other"))
        let outside = elsewhere.appendingPathComponent("com.example.agent.plist")
        try FileManager.default.copyItem(at: mine.plistURL, to: outside)
        let link = home.appendingPathComponent("Library/LaunchAgents/linked.plist")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        for refused in [copy(mine, scope: .globalDaemon), copy(mine, kind: .readOnly), copy(mine, label: "bad label; rm"),
                        copy(mine, url: outside), copy(mine, url: link)] {
            XCTAssertFalse(actions.canChange(refused), "\(refused)")
            do {
                try await actions.setEnabled(false, refused)
                XCTFail("Expected a refusal")
            } catch {
                XCTAssertEqual(error, .notManageable)
            }
        }
    }

    func testRemovesOnlyLeftoverUserAgentsThroughTheTrash() async throws {
        let home = try fixture()
        let working = try userAgent(home: home, label: "com.example.working")
        let leftover = try userAgent(home: home, label: "com.example.gone", leftover: true)
        let calls = CallLog()
        let trashed = TrashLog()
        let actions = StartupItemActions(home: home, uid: 501, execute: { _, arguments, _ in
            await calls.append(arguments)
            return .init(status: 0, output: "", errorOutput: "")
        }, trash: { requests in
            await trashed.append(requests)
            return requests.map { FileTrashResult(source: $0.url, trashURL: URL(fileURLWithPath: "/tmp/t"), error: nil) }
        })
        XCTAssertFalse(actions.canRemove(working), "A working agent is turned off, not removed")
        XCTAssertTrue(actions.canRemove(leftover))
        try await actions.remove(leftover)
        let recorded = await calls.entries
        XCTAssertEqual(recorded, [["bootout", "gui/501/com.example.gone"]], "Stopped before its plist goes")
        let requests = await trashed.requests
        XCTAssertEqual(requests.map(\.url.lastPathComponent), ["com.example.gone.plist"])
        XCTAssertNoThrow(try requests.first?.validate(), "The request passes FileRemoval's protected-path checks")
    }

    func testRefusesToRemoveAFileThatChangedSinceTheScan() async throws {
        let home = try fixture()
        let leftover = try userAgent(home: home, leftover: true)
        try plist(["Label": "com.example.agent", "Program": "/usr/bin/true", "RunAtLoad": true]).write(to: leftover.plistURL)
        let calls = CallLog()
        let actions = StartupItemActions(home: home, uid: 501, execute: { _, arguments, _ in
            await calls.append(arguments)
            return .init(status: 0, output: "", errorOutput: "")
        }, trash: { _ in
            XCTFail("A changed file must not reach the Trash")
            return []
        })
        do {
            try await actions.remove(leftover)
            XCTFail("Expected a refusal")
        } catch {
            XCTAssertEqual(error, .removalFailed(FileServiceError.changed.localizedDescription))
        }
        let recorded = await calls.entries
        XCTAssertEqual(recorded, [], "The job is not stopped either")
        let unscanned = UnreadableStartupFile(url: leftover.plistURL, scope: .userAgent, problem: .malformed)
        do {
            try await actions.remove(unscanned)
            XCTFail("Expected a refusal without a scanned identity")
        } catch {
            XCTAssertEqual(error, .removalFailed(FileServiceError.changed.localizedDescription))
        }
    }

    func testRemovalFailureIsReported() async throws {
        let home = try fixture()
        let leftover = try userAgent(home: home, leftover: true)
        let actions = StartupItemActions(home: home, uid: 501, execute: { _, _, _ in .init(status: 0, output: "", errorOutput: "") },
                                         trash: { requests in requests.map { FileTrashResult(source: $0.url, trashURL: nil, error: "Denied") } })
        do {
            try await actions.remove(leftover)
            XCTFail("Expected a failure")
        } catch {
            XCTAssertEqual(error, .removalFailed("Denied"))
        }
    }

    func testCommandsToCopyForItemsInstalledForEveryUser() throws {
        let actions = StartupItemActions(home: try fixture(), uid: 501, execute: { _, _, _ in .init(status: 0, output: "", errorOutput: "") },
                                         trash: { _ in [] })
        func item(_ label: String, _ path: String, _ scope: StartupScope, _ kind: StartupClass = .systemManaged) -> StartupItem {
            StartupItem(label: label, plistURL: URL(fileURLWithPath: path), scope: scope, kind: kind, program: nil, script: nil, owner: nil,
                        runsAtLoad: false, keepsAlive: false, state: .enabled, isLeftover: true)
        }
        XCTAssertEqual(actions.administratorCommand(for: item("org.openvpn.helper", "/Library/LaunchDaemons/org.openvpn.helper.plist", .globalDaemon)),
                       "sudo launchctl bootout system/org.openvpn.helper; sudo mv -i '/Library/LaunchDaemons/org.openvpn.helper.plist' ~/.Trash/")
        XCTAssertEqual(actions.administratorCommand(for: item("com.vendor.agent", "/Library/LaunchAgents/it's.plist", .globalAgent)),
                       "launchctl bootout gui/501/com.vendor.agent; sudo mv -i '/Library/LaunchAgents/it'\\''s.plist' ~/.Trash/", "Paths are quoted")
        XCTAssertNil(actions.administratorCommand(for: item("com.apple.x", "/Library/LaunchDaemons/com.apple.x.plist", .globalDaemon, .readOnly)))
        XCTAssertNil(actions.administratorCommand(for: item("bad label", "/Library/LaunchDaemons/x.plist", .globalDaemon)))
        XCTAssertNil(actions.administratorCommand(for: item("com.example.a", "/u/Library/LaunchAgents/a.plist", .userAgent, .direct)))
        XCTAssertEqual(actions.administratorCommand(for: UnreadableStartupFile(url: URL(fileURLWithPath: "/Library/LaunchDaemons/x.plist"),
                                                                               scope: .globalDaemon, problem: .unreadable)),
                       "sudo mv -i '/Library/LaunchDaemons/x.plist' ~/.Trash/")
        XCTAssertNil(actions.administratorCommand(for: item("com.example.a\n", "/Library/LaunchDaemons/a.plist", .globalDaemon)),
                     "A label ending in a line break would split the command")
    }
}

private actor CallLog {
    private(set) var entries: [[String]] = []
    func append(_ entry: [String]) { entries.append(entry) }
}

private actor TrashLog {
    private(set) var requests: [FileTrashRequest] = []
    func append(_ batch: [FileTrashRequest]) { requests += batch }
}
