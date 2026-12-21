import Darwin
import Synchronization
import XCTest
@testable import MacPocketCore
@testable import MacPocketProcesses

/// Named presets: what the path or the arguments show, how arguments are read and remembered, and how a preset
/// exemption is stored.
final class ForgottenPresetTests: XCTestCase {
    private static let user: UInt32 = 501

    func testPathsNameXcodeHelpersModelServersAndContainerVMs() {
        let cases: [(String, ForgottenPreset?)] = [
            ("/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/sourcekitd.framework/Versions/A/XPCServices/SourceKitService.xpc/Contents/MacOS/SourceKitService", .sourceKit),
            ("/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift-frontend", .swiftCompiler),
            ("/Applications/Xcode.app/Contents/SharedFrameworks/XCBuild.framework/Versions/A/PlugIns/XCBBuildService.bundle/Contents/MacOS/XCBBuildService", .xcodeBuildService),
            ("/Applications/Xcode.app/Contents/SharedFrameworks/SwiftBuild.framework/Versions/A/PlugIns/SWBBuildService.bundle/Contents/MacOS/SWBBuildService", .xcodeBuildService),
            ("/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/Library/Xcode/Plug-ins/IDEInterfaceBuilderCocoaTouchIntegration.ideplugin/Contents/Resources/IBAgent-iOS", .interfaceBuilder),
            ("/Applications/Xcode.app/Contents/SharedFrameworks/LLDB.framework/Versions/A/Resources/lldb-rpc-server", .debugger),
            ("/opt/homebrew/Cellar/ollama/0.9.0/bin/ollama", .ollama),
            ("/Applications/Ollama.app/Contents/MacOS/Ollama", .ollama),
            ("/Applications/LM Studio.app/Contents/Frameworks/LM Studio Helper.app/Contents/MacOS/LM Studio Helper", .lmStudio),
            ("/Users/me/.lmstudio/llmster/0.0.1/llmster", .lmStudio),
            ("/Applications/Docker.app/Contents/MacOS/com.docker.backend", .docker),
            ("/Applications/Docker.app/Contents/MacOS/com.docker.virtualization", .docker),
            ("/Applications/OrbStack.app/Contents/Frameworks/OrbStack Helper.app/Contents/MacOS/OrbStack Helper", .orbStack),
            ("/Applications/Docker.app/Contents/Resources/bin/docker", nil),
            ("/Applications/Docker.app/Contents/MacOS/Docker Desktop.app/Contents/MacOS/Docker Desktop", nil),
            ("/Applications/OrbStack.app/Contents/MacOS/bin/orb", nil),
            ("/usr/local/bin/node", nil),
            ("/Library/Java/JavaVirtualMachines/temurin-21.jdk/Contents/Home/bin/java", nil),
            ("/usr/local/bin/my-ollama-wrapper", nil),
        ]
        for (path, preset) in cases {
            XCTAssertEqual(ForgottenPreset.recognize(executablePath: path), preset, path)
        }
        XCTAssertTrue(ForgottenPreset.docker.isVirtualMachine)
        XCTAssertTrue(ForgottenPreset.orbStack.isVirtualMachine)
        XCTAssertEqual(ForgottenPreset.allCases.filter(\.isVirtualMachine), [.docker, .orbStack])
    }

    func testArgumentsAreMatchedAsWholeTokens() {
        XCTAssertEqual(ForgottenPreset.recognize(arguments: ["java", "-Xmx2g", "-cp", "/x/gradle-daemon-main-8.10.jar",
                                                             "org.gradle.launcher.daemon.bootstrap.GradleDaemon", "8.10"]), .gradleDaemon)
        XCTAssertEqual(ForgottenPreset.recognize(arguments: ["java", "-cp", "/x/kotlin-daemon.jar",
                                                             "org.jetbrains.kotlin.daemon.KotlinCompileDaemon", "--daemon-runFilesPath"]),
                       .kotlinDaemon)
        XCTAssertEqual(ForgottenPreset.recognize(arguments: ["python3", "-m", "ipykernel_launcher", "-f", "/tmp/kernel-1.json"]),
                       .jupyterKernel)
        XCTAssertEqual(ForgottenPreset.recognize(arguments: ["python", "/site-packages/ipykernel_launcher.py", "-f", "k.json"]),
                       .jupyterKernel)
        XCTAssertNil(ForgottenPreset.recognize(arguments: ["java", "-Dmain=org.gradle.launcher.daemon.bootstrap.GradleDaemon", "App"]),
                     "part of another argument is not the main class")
        XCTAssertNil(ForgottenPreset.recognize(arguments: ["python3", "notes_about_ipykernel_launcher.txt"]))
        XCTAssertEqual(ForgottenPreset.recognize(arguments: ["python3", "-m", "ipykernel", "-f", "k.json"]), .jupyterKernel)
        XCTAssertEqual(ForgottenPreset.recognize(arguments: ["python3", "/opt/homebrew/bin/jupyter-kernel", "--kernel=python3"]),
                       .jupyterKernel, "`jupyter kernel` runs as the jupyter-kernel script")
        XCTAssertNil(ForgottenPreset.recognize(arguments: ["python3", "-m", "pip", "install", "ipykernel"]),
                     "installing the package is not a kernel")
        XCTAssertNil(ForgottenPreset.recognize(arguments: ["python3", "/opt/homebrew/bin/jupyter-lab"]), "the server itself")
        XCTAssertNil(ForgottenPreset.recognize(arguments: []))
    }

    func testOnlyJavaAndPythonNeedArguments() {
        XCTAssertTrue(ForgottenPreset.needsArguments(executablePath: "/usr/bin/java"))
        XCTAssertTrue(ForgottenPreset.needsArguments(executablePath: "/opt/homebrew/bin/python3.13"))
        XCTAssertTrue(ForgottenPreset.needsArguments(
            executablePath: "/Library/Frameworks/Python.framework/Versions/3.12/Resources/Python.app/Contents/MacOS/Python"))
        XCTAssertFalse(ForgottenPreset.needsArguments(executablePath: "/usr/local/bin/node"))
        XCTAssertFalse(ForgottenPreset.needsArguments(executablePath: "/usr/local/bin/javac"))
    }

    // MARK: KERN_PROCARGS2

    private func procargs(argc: Int32, path: String, padding: Int, strings: [String]) -> [UInt8] {
        var bytes = withUnsafeBytes(of: argc) { Array($0) }
        bytes += Array(path.utf8) + [0] + [UInt8](repeating: 0, count: padding)
        for string in strings { bytes += Array(string.utf8) + [0] }
        return bytes
    }

    func testParsingStopsAtArgcAndNeverReachesTheEnvironment() throws {
        let bytes = procargs(argc: 3, path: "/usr/bin/java", padding: 5,
                             strings: ["java", "-jar", "app-ü.jar", "TOKEN=secret", "HOME=/Users/me"])
        XCTAssertEqual(DarwinProcessArguments.parse(bytes[...]), ["java", "-jar", "app-ü.jar"])
    }

    func testParsingATruncatedOrEmptyBufferIsSafe() {
        XCTAssertNil(DarwinProcessArguments.parse([1, 0][...]))
        XCTAssertEqual(DarwinProcessArguments.parse(procargs(argc: 0, path: "/bin/x", padding: 0, strings: [])[...]), [])
        let truncated = Array(procargs(argc: 4, path: "/bin/x", padding: 1, strings: ["x", "abc"]).dropLast())
        XCTAssertEqual(DarwinProcessArguments.parse(truncated[...]), ["x", "abc"])
    }

    func testReadingThisProcessesArguments() throws {
        let arguments = try XCTUnwrap(DarwinProcessArguments().arguments(of: getpid()))
        XCTAssertEqual(arguments.count, CommandLine.arguments.count)
        XCTAssertEqual(arguments.last, CommandLine.arguments.last)
    }

    // MARK: Remembered per run

    private final class FakeReader: ProcessArgumentsReading {
        let table: [Int32: [String]]
        let reads = Mutex<[Int32]>([])
        init(_ table: [Int32: [String]]) { self.table = table }
        func arguments(of pid: Int32) -> [String]? {
            reads.withLock { $0.append(pid) }
            return table[pid]
        }
    }

    private func entry(_ pid: Int32, _ path: String, start: UInt64 = 1_000, uid: UInt32 = user) -> ProcessEntry {
        let identity = ProcessIdentity(pid: pid, startSeconds: start, startMicroseconds: 0, effectiveUserID: uid, realUserID: uid,
                                       executablePath: path)
        return ProcessEntry(pid: pid, name: "", user: "", state: "running", cpuPercent: 0, cpuSampleAvailable: true, residentBytes: 0,
                            memorySampleAvailable: true, threadCount: 1, parentPID: 1, command: path, identity: identity,
                            canTerminate: true)
    }

    func testOnlyTheUsersJavaAndPythonAreReadAndEachRunOnce() {
        let java = "/usr/bin/java", python = "/opt/homebrew/bin/python3"
        let reader = FakeReader([10: ["java", ForgottenPreset.gradleDaemonMainClass], 11: ["python3", "server.py"],
                                 12: ["python3", "-m", "ipykernel_launcher"], 13: ["java", ForgottenPreset.kotlinDaemonMainClass]])
        let processes = [entry(10, java), entry(11, python), entry(12, python), entry(13, java, uid: 0),
                         entry(14, "/usr/local/bin/node")]
        var cache = ForgottenArgumentPresets()
        let first = cache.presets(for: processes, userID: Self.user, reader: reader) { _ in (1_000, 0) }
        XCTAssertEqual(first, [10: .gradleDaemon, 12: .jupyterKernel])
        XCTAssertEqual(reader.reads.withLock { $0 }.sorted(), [10, 11, 12], "root's java and node are never read")

        let second = cache.presets(for: processes, userID: Self.user, reader: reader) { _ in (1_000, 0) }
        XCTAssertEqual(second, first)
        XCTAssertEqual(reader.reads.withLock { $0 }.count, 3, "a known run, with or without a preset, is not read again")

        // PID 10 is taken over by another java: a new run, read again.
        let reused = [entry(10, java, start: 5_000)] + processes.dropFirst()
        _ = cache.presets(for: reused, userID: Self.user, reader: reader) { $0 == 10 ? (5_000, 0) : (1_000, 0) }
        XCTAssertEqual(reader.reads.withLock { $0 }.count, 4)
    }

    func testArgumentsThatCouldNotBeReadAreReadAgainNextPass() {
        let reader = FakeReader([:])
        let processes = [entry(12, "/opt/homebrew/bin/python3")]
        var cache = ForgottenArgumentPresets()
        XCTAssertEqual(cache.presets(for: processes, userID: Self.user, reader: reader) { _ in (1_000, 0) }, [:])
        XCTAssertEqual(cache.presets(for: processes, userID: Self.user, reader: reader) { _ in (1_000, 0) }, [:])
        XCTAssertEqual(reader.reads.withLock { $0 }, [12, 12], "a failed read is not remembered as no preset")
    }

    func testAProcessWhosePIDChangedHandsWhileReadIsLeftOutAndReadAgain() {
        let reader = FakeReader([10: ["java", ForgottenPreset.gradleDaemonMainClass]])
        let processes = [entry(10, "/usr/bin/java")]
        var cache = ForgottenArgumentPresets()
        XCTAssertEqual(cache.presets(for: processes, userID: Self.user, reader: reader) { _ in (9_999, 0) }, [:])
        XCTAssertEqual(cache.presets(for: processes, userID: Self.user, reader: reader) { _ in (1_000, 0) }, [10: .gradleDaemon])
        XCTAssertEqual(reader.reads.withLock { $0 }.count, 2)
    }

    // MARK: Stored exemptions

    func testAPresetExemptionRoundTripsAndOlderOrNewerDataStillDecodes() throws {
        var settings = ForgottenGuardSettings()
        settings.exemptions = [ForgottenExemption(target: .preset(.gradleDaemon), label: "Gradle daemon", addedAt: Date(timeIntervalSince1970: 1))]
        let decoded = try JSONDecoder().decode(ForgottenGuardSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded.exemptions.map(\.target), [.preset(.gradleDaemon)])

        let json = #"""
        {"enabled": true, "cpuPercent": 25, "sustainedMinutes": 30, "policies": {"other": "auto"}, "autoGraceSeconds": 60,
         "stricterOnBattery": true,
         "exemptions": [{"executablePath": "/usr/bin/yes", "label": "yes", "addedAt": 10},
                        {"preset": "someFutureTool", "label": "?", "addedAt": 10},
                        {"preset": "jupyterKernel", "addedAt": 10}]}
        """#
        let mixed = try JSONDecoder().decode(ForgottenGuardSettings.self, from: Data(json.utf8))
        XCTAssertEqual(mixed.exemptions.map(\.target), [.executablePath("/usr/bin/yes"), .preset(.jupyterKernel)],
                       "an unknown preset drops alone")
        XCTAssertEqual(mixed.policy(for: .other), .auto)
    }
}
