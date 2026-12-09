import Darwin
import Foundation

/// A well-known kind of developer leftover the guard can name: Xcode's helpers, Gradle and Kotlin daemons, Jupyter
/// kernels, local model servers and container VMs. A preset only names work that already counts as a finding; it never
/// decides who counts. Decisions are in docs/decisions/0010-forgotten-processes.md (amendment: named presets).
public enum ForgottenPreset: String, CaseIterable, Sendable {
    case sourceKit, swiftCompiler, xcodeBuildService, interfaceBuilder, debugger
    case gradleDaemon, kotlinDaemon, jupyterKernel
    case ollama, lmStudio
    case docker, orbStack

    /// The name people know it by, used as the finding's title.
    public var title: String {
        switch self {
        case .sourceKit: String(localized: "Xcode SourceKit")
        case .swiftCompiler: String(localized: "Swift derleyicisi")
        case .xcodeBuildService: String(localized: "Xcode derleme hizmeti")
        case .interfaceBuilder: String(localized: "Xcode Interface Builder")
        case .debugger: String(localized: "LLDB hata ayıklayıcı")
        case .gradleDaemon: String(localized: "Gradle daemon")
        case .kotlinDaemon: String(localized: "Kotlin derleme daemon’ı")
        case .jupyterKernel: String(localized: "Jupyter çekirdeği")
        case .ollama: String(localized: "Ollama")
        case .lmStudio: String(localized: "LM Studio")
        case .docker: String(localized: "Docker sanal makinesi")
        case .orbStack: String(localized: "OrbStack sanal makinesi")
        }
    }

    /// A container VM: stopping it ends every container inside, with whatever they had not written yet. Never stopped
    /// automatically, and only from the app after an explicit confirmation.
    public var isVirtualMachine: Bool { self == .docker || self == .orbStack }

    /// Holds work in memory that stopping throws away: a loaded model, or a notebook's variables and data. Like a
    /// container VM it is never stopped automatically or from a notification, only after a confirmation in the app.
    public var holdsWorkInMemory: Bool { self == .ollama || self == .lmStudio || self == .jupyterKernel }

    /// Stopping it needs the in-app confirmation, which cannot be turned off.
    public var needsExplicitConfirmation: Bool { isVirtualMachine || holdsWorkInMemory }

    /// Told apart by the arguments, not the executable: they all run as `java` or `python`. Such a preset is what
    /// "Always ignore" records, so ignoring a Gradle daemon does not silence every Java program.
    public var isRecognizedByArguments: Bool { self == .gradleDaemon || self == .kotlinDaemon || self == .jupyterKernel }

    /// The preset an executable path alone shows, or nil.
    public static func recognize(executablePath path: String) -> ForgottenPreset? {
        let name = ForgottenGrouping.fileName(path)
        // Only the processes that run the VM: the `docker` and `orb` command line tools in the same bundles are not.
        if path.contains("/Docker.app/Contents/MacOS/") && name.hasPrefix("com.docker.") { return .docker }
        if path.contains("/OrbStack.app/Contents/") && (name == "OrbStack Helper" || name == "vmgr") { return .orbStack }
        if path.contains("/Ollama.app/Contents/") || name == "ollama" || name.hasPrefix("ollama_") { return .ollama }
        if path.contains("/LM Studio.app/Contents/") || path.contains("/.lmstudio/") { return .lmStudio }
        switch name {
        case "SourceKitService": return .sourceKit
        case "swift-frontend": return .swiftCompiler
        case "XCBBuildService", "SWBBuildService": return .xcodeBuildService
        case "lldb-rpc-server": return .debugger
        default: return name.hasPrefix("IBAgent") ? .interfaceBuilder : nil
        }
    }

    /// Whether the executable is one whose presets need its arguments (`java`, `python3.12`, Python.app's `Python`).
    /// Only these are ever read, a handful per pass.
    public static func needsArguments(executablePath path: String) -> Bool {
        let name = ForgottenGrouping.fileName(path)
        return name == "java" || name.hasPrefix("python") || name == "Python"
    }

    /// The preset an argument vector shows, matched on whole arguments only: a Gradle or Kotlin daemon by its main
    /// class, a Jupyter kernel by `-m ipykernel_launcher` or `-m ipykernel` (or the script path older kernels used),
    /// and `jupyter kernel`, which runs as the `jupyter-kernel` script.
    public static func recognize(arguments: [String]) -> ForgottenPreset? {
        for (index, argument) in arguments.enumerated() {
            switch argument {
            case gradleDaemonMainClass: return .gradleDaemon
            case kotlinDaemonMainClass: return .kotlinDaemon
            case "ipykernel_launcher": return .jupyterKernel
            // Only as the module to run: `pip install ipykernel` names the package too.
            case "ipykernel" where index > 0 && arguments[index - 1] == "-m": return .jupyterKernel
            default:
                if argument.hasSuffix("/ipykernel_launcher.py") || argument.hasSuffix("/jupyter-kernel") { return .jupyterKernel }
            }
        }
        return nil
    }

    static let gradleDaemonMainClass = "org.gradle.launcher.daemon.bootstrap.GradleDaemon"
    static let kotlinDaemonMainClass = "org.jetbrains.kotlin.daemon.KotlinCompileDaemon"
}

/// Reads a process's argument vector. Behind a protocol so the classification is tested with fixed vectors.
public protocol ProcessArgumentsReading: Sendable {
    /// The arguments (without the environment), or nil when they cannot be read.
    func arguments(of pid: Int32) -> [String]?
}

/// `sysctl(KERN_PROCARGS2)`: an `argc`, the executable path, padding, `argc` strings, then the environment. Exactly
/// `argc` strings are parsed; the environment is never looked at, and the buffer is dropped on return.
public struct DarwinProcessArguments: ProcessArgumentsReading {
    public init() {}

    public func arguments(of pid: Int32) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        return Self.parse(buffer.prefix(size))
    }

    static func parse(_ bytes: ArraySlice<UInt8>) -> [String]? {
        let countSize = MemoryLayout<Int32>.size
        guard bytes.count > countSize else { return nil }
        let argc = bytes.prefix(countSize).withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        guard argc > 0 else { return [] }
        var index = bytes.startIndex + countSize
        // The executable path, then the NUL padding before the first argument. An empty `argv[0]` cannot be told from
        // the padding, so then the last string read is the first environment entry: it is only compared with the
        // preset tokens (never `NAME=value` shaped) and dropped with the rest.
        while index < bytes.endIndex, bytes[index] != 0 { index += 1 }
        while index < bytes.endIndex, bytes[index] == 0 { index += 1 }
        var arguments: [String] = []
        while arguments.count < Int(argc), index < bytes.endIndex {
            let end = bytes[index...].firstIndex(of: 0) ?? bytes.endIndex
            arguments.append(String(decoding: bytes[index..<end], as: UTF8.self))
            index = end < bytes.endIndex ? end + 1 : end
        }
        return arguments
    }
}

/// The argument-based presets of one snapshot, remembered per process run so each `java` or `python` is read once
/// in its life. Only the preset is kept, never the arguments.
public struct ForgottenArgumentPresets: Sendable {
    private var known: [ProcessIdentity: ForgottenPreset?] = [:]

    public init() {}

    /// The argument-based preset of every process that has one, by PID. A process whose start time changed while it
    /// was read (its PID was taken over) is left out and read again next pass.
    public mutating func presets(for processes: [ProcessEntry], userID: UInt32, reader: any ProcessArgumentsReading,
                                 startTime: (Int32) -> (UInt64, UInt64)?) -> [Int32: ForgottenPreset] {
        var fresh: [ProcessIdentity: ForgottenPreset?] = [:]
        var result: [Int32: ForgottenPreset] = [:]
        for entry in processes where entry.identity.effectiveUserID == userID && entry.identity.realUserID == userID
            && ForgottenPreset.needsArguments(executablePath: entry.command) {
            let preset: ForgottenPreset?
            if let cached = known[entry.identity] {
                preset = cached
            } else {
                // Arguments that could not be read are not remembered as "no preset": the next pass reads them again.
                guard let arguments = reader.arguments(of: entry.pid), let start = startTime(entry.pid),
                      start == (entry.identity.startSeconds, entry.identity.startMicroseconds) else { continue }
                preset = ForgottenPreset.recognize(arguments: arguments)
            }
            fresh[entry.identity] = preset
            if let preset { result[entry.pid] = preset }
        }
        known = fresh
        return result
    }
}
