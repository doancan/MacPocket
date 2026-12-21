import XCTest
@testable import MacPocketCore
@testable import MacPocketProcesses

final class LongCommandsTests: XCTestCase {
    private func job(_ path: String, _ arguments: [String]) -> String? {
        LongCommands.job(executablePath: path, arguments: arguments)
    }

    func testKnownLongJobsAreNamedAsTyped() {
        XCTAssertEqual(job("/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild", ["xcodebuild", "-scheme", "App", "archive"]), "xcodebuild")
        XCTAssertEqual(job("/usr/bin/swift", ["swift", "build", "-c", "release"]), "swift build")
        XCTAssertEqual(job("/usr/bin/swift", ["swift", "test", "--filter", "X"]), "swift test")
        XCTAssertEqual(job("/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift-build",
                           ["/Applications/Xcode.app/.../swift-build", "--build-tests"]), "swift build")
        XCTAssertEqual(job("/Users/me/.cargo/bin/cargo", ["cargo", "build", "--release"]), "cargo build")
        XCTAssertEqual(job("/opt/homebrew/Cellar/node/22/bin/node", ["node", "/opt/homebrew/bin/npm", "install"]), "npm install")
        XCTAssertEqual(job("/opt/homebrew/Cellar/node/22/bin/node", ["node", "/opt/homebrew/lib/node_modules/npm/bin/npm-cli.js", "ci"]), "npm ci")
        XCTAssertEqual(job("/opt/homebrew/Cellar/node/22/bin/node", ["node", "/Users/me/Library/pnpm/pnpm.cjs", "i"]), "pnpm i")
        XCTAssertEqual(job("/Users/me/Library/pnpm/pnpm", ["pnpm", "install"]), "pnpm install")
        XCTAssertEqual(job("/opt/homebrew/bin/node", ["node", "/opt/homebrew/bin/yarn"]), "yarn", "a bare yarn installs")
        XCTAssertEqual(job("/Users/me/.bun/bin/bun", ["bun", "install"]), "bun install")
        XCTAssertEqual(job("/opt/homebrew/Library/Homebrew/vendor/portable-ruby/current/bin/ruby",
                           ["ruby", "-W1", "--disable=gems,rubyopt", "/opt/homebrew/Library/Homebrew/brew.rb", "upgrade"]), "brew upgrade")
        XCTAssertEqual(job("/usr/local/bin/docker", ["docker", "build", "-t", "app", "."]), "docker build")
        XCTAssertEqual(job("/usr/local/bin/docker", ["docker", "buildx", "build", "."]), "docker build")
        XCTAssertEqual(job("/usr/bin/java", ["java", "-Xmx64m", "-classpath", "gradle-wrapper.jar", "org.gradle.wrapper.GradleWrapperMain", "assemble"]),
                       "gradle")
    }

    /// Servers, daemons and short commands never get a notice: a dev server "finishing" is not news, and a Gradle daemon
    /// outlives the build by hours.
    func testServersDaemonsAndOtherCommandsAreLeftOut() {
        XCTAssertNil(job("/usr/bin/swift", ["swift", "run", "Server"]))
        XCTAssertNil(job("/opt/homebrew/bin/node", ["node", "/opt/homebrew/bin/npm", "run", "dev"]))
        XCTAssertNil(job("/Users/me/.bun/bin/bun", ["bun", "run", "dev"]))
        XCTAssertNil(job("/opt/homebrew/bin/node", ["node", "server.js"]))
        XCTAssertNil(job("/usr/bin/java", ["java", "org.gradle.launcher.daemon.bootstrap.GradleDaemon", "8.10"]))
        XCTAssertNil(job("/usr/local/bin/docker", ["docker", "run", "-it", "app"]))
        XCTAssertNil(job("/opt/homebrew/Library/Homebrew/vendor/portable-ruby/current/bin/ruby",
                         ["ruby", "/opt/homebrew/Library/Homebrew/brew.rb", "list"]))
        XCTAssertNil(job("/bin/sleep", ["sleep", "600"]))
        XCTAssertNil(job("/usr/bin/swift", []))
    }

    func testOnlyExecutablesThatCanBeAJobHaveTheirArgumentsRead() {
        XCTAssertTrue(LongCommands.isCandidate(executablePath: "/opt/homebrew/bin/node"))
        XCTAssertTrue(LongCommands.isCandidate(executablePath: "/usr/bin/java"))
        XCTAssertFalse(LongCommands.isCandidate(executablePath: "/Applications/Safari.app/Contents/MacOS/Safari"))
        XCTAssertFalse(LongCommands.isCandidate(executablePath: "/bin/zsh"))
    }

    private func entry(_ pid: Int32, parent: Int32, started: UInt64, uid: UInt32 = 501) -> ProcessEntry {
        let identity = ProcessIdentity(pid: pid, startSeconds: started, startMicroseconds: 0, effectiveUserID: uid, realUserID: uid,
                                       executablePath: "/usr/bin/swift")
        return ProcessEntry(pid: pid, name: "swift", user: "me", state: "running", cpuPercent: 0, cpuSampleAvailable: true,
                            residentBytes: 0, memorySampleAvailable: true, threadCount: 1, parentPID: parent,
                            command: "/usr/bin/swift", identity: identity, canTerminate: true)
    }

    /// One notice per job: `swift build` starts `swift-build`, which is a job too; only the command the person typed is
    /// watched, once it has run for two minutes, and only in a terminal.
    func testOneNoticePerJobForCommandsRunningLongEnoughInATerminal() {
        let now = Date(timeIntervalSince1970: 10_000)
        let typed = entry(100, parent: 50, started: 9_700)
        let child = entry(101, parent: 100, started: 9_700)
        let young = entry(200, parent: 50, started: 9_950)
        let noTerminal = entry(300, parent: 1, started: 9_000)
        let otherUser = entry(400, parent: 50, started: 9_000, uid: 0)
        let handled = entry(500, parent: 50, started: 9_000)
        let picked = LongCommands.toWatch(
            among: [typed, child, young, noTerminal, otherUser, handled],
            jobs: [100: "swift build", 101: "swift build", 200: "cargo build", 300: "xcodebuild", 400: "xcodebuild", 500: "swift test"],
            terminals: [100: 1, 101: 1, 200: 1, 400: 1, 500: 1], userID: 501, now: now, handled: [handled.identity])
        XCTAssertEqual(picked.map(\.entry.pid), [100])
        XCTAssertEqual(picked.first?.job, "swift build")
    }
}
