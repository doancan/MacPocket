import MacPocketBenchmark
import AppKit
import Foundation
import MacPocketCore
import Darwin

@main
struct MacPocketProbe {
    /// Samples as the app does while a list of CPU users is visible: the header first, then the list against it.
    private static func cpuAccounting(samples: Int, interval: Double) async throws {
        let system = SystemMonitor(), monitor = ProcessMonitor()
        let cores = Double(max(1, ProcessInfo.processInfo.activeProcessorCount))
        for index in 0...max(1, samples) {
            let header = try await system.snapshot().cpuTotalPercent
            let costBefore = usedMilliseconds()
            let snapshot = try await monitor.snapshotAccountingForCPU(systemCPUPercent: header)
            let cost = usedMilliseconds() - costBefore
            if index > 0, let header, let remainder = snapshot.unattributedCPUPercent {
                let rows = (snapshot.processes + snapshot.otherUserProcesses).sorted { $0.cpuPercent > $1.cpuPercent }
                let total = rows.reduce(0) { $0 + $1.cpuPercent } / cores
                let shortLived = rows.reduce(0) { $0 + ($1.shortLivedCPUPercent ?? 0) } / cores
                let otherUsers = snapshot.otherUserProcesses.reduce(0) { $0 + $1.cpuPercent } / cores
                print(String(format: "header %5.1f | own %5.1f | other users %4.1f | short-lived %5.1f | remainder %4.1f | rows + remainder - header %+.2f | cost %.1f ms",
                             header, total - shortLived - otherUsers, otherUsers, shortLived, remainder, total + remainder - header, cost))
                for row in rows.prefix(6) {
                    let share = row.shortLivedCPUPercent.map { String(format: " (short-lived %.1f%%)", $0 / cores) } ?? ""
                    print(String(format: "    %5.1f%%  ", row.cpuPercent / cores) + "\(row.name) [\(row.pid)]\(share) \((row.shortLivedNames ?? []).joined(separator: ", "))")
                }
            }
            if index < samples { try await Task.sleep(for: .seconds(interval)) }
        }
    }

    /// CPU time of this process and of the tools it ran.
    private static func usedMilliseconds() -> Double {
        [RUSAGE_SELF, RUSAGE_CHILDREN].reduce(0) { total, scope in
            var usage = rusage()
            getrusage(scope, &usage)
            return total + Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) * 1000 + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1000
        }
    }

    static func main() async {
        do {
            let arguments = Array(CommandLine.arguments.dropFirst())
            switch arguments.first ?? "help" {
            case "switcher":
                let request = SwitcherCLIRequest(command: try SwitcherCLICommand.parse(Array(arguments.dropFirst())))
                let response = try await Task.detached { try SwitcherCLITransport.send(request) }.value
                try output(response)
                if response.errorCode != nil { exit(2) }
            case "usb-eject":
                let disks = try await USBEject.load()
                try output(disks.map { ["id": $0.id, "name": $0.name, "mounts": $0.mountPaths.joined(separator: ", ")] })
            case "system":
                let monitor = SystemMonitor()
                _ = try await monitor.snapshot()
                try await Task.sleep(for: .milliseconds(700))
                try output(try await monitor.snapshot())
            case "processes":
                let monitor = ProcessMonitor()
                _ = try await monitor.snapshot()
                try await Task.sleep(for: .milliseconds(700))
                let snapshot = try await monitor.snapshot()
                try output(snapshot)
            case "cpu":
                // `cpu [samples] [seconds]`: how the process list accounts for the Mac's CPU, and what a sample costs.
                try await cpuAccounting(samples: arguments.count > 1 ? Int(arguments[1]) ?? 5 : 5,
                                        interval: arguments.count > 2 ? Double(arguments[2]) ?? 2 : 2)
            case "diagnostic":
                guard (2...3).contains(arguments.count),
                      let diagnostic = SystemDiagnostic(rawValue: arguments[1]) else {
                    throw ProbeError.usage("diagnostic: " + SystemDiagnostic.allCases.map(\.rawValue).joined(separator: ", "))
                }
                var processID: Int32?
                if arguments.count == 3 {
                    if arguments[2] == "self" { processID = getpid() }
                    else if let pid = Int32(arguments[2]), pid > 0 { processID = pid }
                    else { throw ProbeError.usage("diagnostic openFiles <positive PID|self>") }
                }
                try output(try await SystemDiagnostics.run(diagnostic, processID: processID))
            case "terminate":
                guard arguments.count >= 2, let pid = Int32(arguments[1]), pid > 1,
                      arguments.dropFirst(2).allSatisfy({ $0 == "--force" }) else {
                    throw ProbeError.usage("terminate <PID> [--force]")
                }
                let monitor = ProcessMonitor()
                _ = try await monitor.snapshot()
                try await monitor.terminate(pid: pid, force: arguments.contains("--force"))
                try output(["status": "signal-sent", "pid": String(pid)])
            case "windows":
                let report = await WindowCatalog().snapshot()
                let rows = WindowFiltering.apply(report.windows, includeWindowless: arguments.contains("--all")).map { window in
                    ProbeWindow(id: window.id, windowID: window.windowID, application: window.application, title: window.title,
                                minimized: window.minimized, hidden: window.hidden, otherSpace: window.otherSpace,
                                display: window.displayID, actionable: window.windowAccessible)
                }
                try output(ProbeWindowList(accessibility: report.accessibilityGranted, otherSpacesVisible: report.otherSpacesVisible,
                                           partial: report.partial, windows: rows))
            case "focus":
                guard arguments.count == 2 else { throw ProbeError.usage("focus <windowID|id>") }
                let catalog = WindowCatalog()
                let report = await catalog.snapshot()
                guard let target = report.windows.first(where: { $0.id == arguments[1] || $0.windowID.map(String.init) == arguments[1] }) else {
                    throw ProbeError.usage("Pencere bulunamadı: \(arguments[1]). `windows` ile listele.")
                }
                try await catalog.focus(target.id)
                try output(["status": "focused", "application": target.application, "title": target.title])
            case "thumbnail":
                guard arguments.count == 3 else { throw ProbeError.usage("thumbnail <windowID> <output.png>") }
                let report = await WindowCatalog().snapshot()
                guard let target = report.windows.first(where: { $0.windowID.map(String.init) == arguments[1] }) else {
                    throw ProbeError.usage("Pencere bulunamadı: \(arguments[1])")
                }
                try await WindowPreviewProvider().preview(target).write(to: URL(fileURLWithPath: arguments[2]))
                try output(["status": "saved", "path": arguments[2]])
            case "connection":
                let measurement = await ConnectionDiagnostics.measure(hasLink: true, wifiRSSI: nil)
                func text(_ probe: ConnectionProbe?) -> String {
                    guard let probe else { return "-" }
                    return probe.milliseconds.map { String(format: "%.1f ms, %.0f%% loss", $0, probe.loss * 100) } ?? "unreachable"
                }
                try output(["verdict": ConnectionDiagnosis.verdict(measurement).rawValue, "gateway": measurement.gateway ?? "-",
                            "router": text(measurement.router), "internet": text(measurement.internet), "dns": text(measurement.dns)])
            case "system-data":
                try await systemData(Array(arguments.dropFirst()))
            case "startup":
                let snapshot = await StartupItems.load()
                try output(snapshot.items.map { ["label": $0.label, "class": $0.kind.rawValue, "scope": $0.scope.rawValue, "state": String(describing: $0.state),
                                                 "leftover": String($0.isLeftover),
                                                 "app": $0.owner?.name ?? "", "stateKnown": String(snapshot.stateKnown)] }
                           + snapshot.unreadable.map { ["file": $0.url.path, "problem": String(describing: $0.problem)] })
            case "lan", "lan-macs":
                // `lan` scans the primary network; `lan 192.168.2.0/24` scans a routed range.
                var result: LANScanResult
                if arguments.count > 1, let subnet = LANSubnet.parse(cidr: arguments[1]) {
                    let network = LANScanner.customNetwork(subnet, name: arguments[1], attached: await LANScanner.availableNetworks())
                    result = try await LANScanner.scan(networks: [network])[0]
                } else {
                    result = try await LANScanner.scan()
                }
                if arguments.first == "lan-macs" {
                    let interface = result.network.isLocal ? result.network.interface : result.network.viaInterface
                    let entries = try await LANOnLinkProbe.run(subnet: result.network.subnet, interface: interface,
                                                               hosts: result.network.subnet.hosts.map(IPv4.text))
                    result = result.mergingARP(entries)
                }
                print("\(result.network.interface) \(result.network.address) \(result.network.subnet.description) gateway \(result.network.gateway ?? "-")")
                for device in result.devices {
                    let latency = device.latency.map { String(format: "%.0f ms", $0 * 1000) } ?? "-"
                    print([device.ip, device.mac ?? "-", device.kind.rawValue, latency, device.displayName ?? "-",
                           device.model ?? "", device.services.sorted().joined(separator: ","),
                           device.mac.map { _ in device.macSource.rawValue } ?? ""].joined(separator: " | "))
                }
            case "lan-networks":
                for network in await LANScanner.availableNetworks() {
                    print([network.interface, network.name, network.kind.rawValue, network.address, network.subnet.description,
                           network.gateway ?? "-", network.isPrimary ? "primary" : ""].joined(separator: " | "))
                }
            case "power-schedule":
                print(PowerScheduleReader.read())
            case "maintenance":
                // `maintenance` lists tasks and support; `maintenance run <id>` runs one ready task.
                let tasks = MaintenanceCatalog.tasks()
                if arguments.count == 3, arguments[1] == "run" {
                    guard let task = tasks.first(where: { $0.id.rawValue == arguments[2] }) else {
                        throw ProbeError.usage("maintenance run <\(tasks.map(\.id.rawValue).joined(separator: "|"))>")
                    }
                    let result = await MaintenanceRunner.run([task])
                    try output(result.map { ["task": $0.task.id.rawValue, "outcome": "\($0.outcome)"] })
                } else {
                    try output(tasks.map { ["task": $0.id.rawValue, "support": "\($0.support)"] })
                }
            case "fans":
                guard let transport = AppleSMCTransport() else { throw ProbeError.usage("AppleSMC is not reachable") }
                try output(try fanReport(FanController(transport: transport)))
            case "fan-set":
                guard arguments.count == 3, let fan = Int(arguments[1]), let rpm = Double(arguments[2]) else {
                    throw ProbeError.usage("fan-set <fan> <rpm> (needs root; ends with fan-release)")
                }
                guard let transport = AppleSMCTransport() else { throw ProbeError.usage("AppleSMC is not reachable") }
                let controller = FanController(transport: transport)
                try controller.setTarget(fan: fan, rpm: rpm)
                try output(try fanReport(controller))
            case "fan-release":
                guard let transport = AppleSMCTransport() else { throw ProbeError.usage("AppleSMC is not reachable") }
                let controller = FanController(transport: transport)
                controller.releaseAll()
                try output(try fanReport(controller))
            case "ddc":
                // Read-only: brightness, speaker volume and mute of every external display that answers
                // DDC/CI.
                try output(DisplayRegistry.scan().map { display -> [String: String] in
                    var row = ["vendor": String(display.vendor), "product": String(display.product)]
                    guard let id = display.avServiceID, let channel = DDCChannel(registryID: id) else { row["ddc"] = "none"; return row }
                    for (name, code) in [("brightness", VCPCode.brightness), ("volume", .volume), ("mute", .audioMute)] {
                        row[name] = channel.get(code).map { "\($0.current)/\($0.maximum)" } ?? "no reply"
                    }
                    return row
                })
            case "ddc-set":
                // Development aid: ddc-set <display index> <brightness|volume|mute> <value>
                guard arguments.count == 4, let index = Int(arguments[1]), let value = UInt16(arguments[3]),
                      let code = ["brightness": VCPCode.brightness, "volume": .volume, "mute": .audioMute][arguments[2]] else {
                    throw ProbeError.usage("ddc-set <display index> <brightness|volume|mute> <value>")
                }
                let displays = DisplayRegistry.scan().filter { $0.avServiceID != nil }
                guard displays.indices.contains(index), let id = displays[index].avServiceID, let channel = DDCChannel(registryID: id) else {
                    throw ProbeError.usage("no DDC display at index \(index)")
                }
                let written = channel.set(code, value: value)
                usleep(100_000)
                try output(["written": "\(written)", "readBack": channel.get(code).map { "\($0.current)/\($0.maximum)" } ?? "no reply"])
            case "benchmark":
                try await benchmark(Array(arguments.dropFirst()))
            case "disk-connection":
                let paths = arguments.count > 1 ? Array(arguments.dropFirst()) : DiskBenchmarkVolume.available().map(\.path)
                for path in paths {
                    let connection = DiskConnection.read(volumePath: path)
                    print("\(path): " + (connection.map { connection in
                        var parts = ["bus=\(connection.bus.rawValue)", connection.isExternal ? "external" : "internal"]
                        if let model = connection.deviceModel { parts.append("model=\(model)") }
                        if let link = connection.negotiatedLink { parts.append("link=\(link.label)") }
                        if let link = connection.deviceMaximumLink { parts.append("drive-max=\(link.label)") }
                        if let link = connection.slotMaximumLink { parts.append("slot-max=\(link.label)") }
                        if let thunderbolt = connection.thunderbolt { parts.append(thunderbolt.label) }
                        if let enclosure = connection.enclosureName { parts.append("enclosure=\(enclosure)") }
                        if let usb = connection.usbLinkBitsPerSecond { parts.append(String(format: "usb=%.0f Gb/s", usb / 1e9)) }
                        if let ceiling = connection.ceiling {
                            let reason = switch ceiling.limit {
                            case let .pcieLink(running, capable): "link \(running.label) below drive \(capable.label)"
                            case let .thunderboltTunnel(generation): "\(generation.label) tunnel"
                            case let .usb(bits): String(format: "USB %.0f Gb/s", bits / 1e9)
                            }
                            parts.append(String(format: "ceiling=%.2f GB/s (%@)", ceiling.bytesPerSecond / 1e9, reason))
                        }
                        return parts.joined(separator: " ")
                    } ?? "no local device"))
                }
            case "stress":
                try await stress(Array(arguments.dropFirst()))
            case "help", "--help", "-h":
                print("""
                macpocket-probe — native MacPocket development and validation tool
                  system                       Live CPU, RAM, volumes and power snapshot
                  ddc                          External displays: DDC brightness, speaker volume and mute (read-only)
                  processes                    Live process snapshot (interval CPU)
                  diagnostic <name> [PID]      Fixed read-only diagnostic; PID/self for openFiles
                  terminate <PID> [--force]    Signal an eligible same-user process
                  windows [--all]              Switchable windows on every Space (--all adds windowless apps)
                  switcher list [--detailed]
                  switcher focus <id> | switcher focus --mru <n>
                  switcher show [1…9] | switcher hide | switcher status
                  \(String(localized: "Komutlar çalışan MacPocket'a bağlanır. Profil ve MRU sırası 1'den başlar; show paneli açar, hide seçim yapmadan kapatır. status panelin görünürlüğünü bildirir."))
                  focus <windowID|id>          Bring a window to the front (switches Space when needed)
                  thumbnail <windowID> <png>   Capture one window (Screen Recording access required)
                  startup                      launchd startup items by class (read-only)
                  maintenance [run <id>]       Maintenance tasks and support; run one ready task
                  cleanup                      Read-only cleanup scan summary per target
                  connection                   Router, internet and DNS round trips with a verdict
                  system-data [--json]         What fills System Data, item by item (read-only)
                  system-data free <GB>        The least worrying selection that frees this much (read-only)
                  system-data clean [--apply]  Safe items needing no password; prints the plan, --apply removes them
                  fans                         Fan RPM, range and mode (read-only)
                  fan-set <fan> <rpm>          Set one fan's speed, verified by readback (needs root)
                  fan-release                  Hand every fan back to the system (needs root)
                  benchmark [cpu|gpu|memory|disk…] [--disk-volume PATH]… [--disk-size MiB]
                                               Run benchmarks (all when none named); progress on stderr, result JSON on stdout
                  stress [cpu] [gpu] [memory] [--seconds N]
                                               Sustained load with per-second rates and a stability figure (Ctrl-C stops)
                Diagnostics: \(SystemDiagnostic.allCases.map(\.rawValue).joined(separator: ", "))
                """)
            default:
                throw ProbeError.usage("Unknown command. Use --help.")
            }
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
            FileHandle.standardError.write(Data("MacPocket: \(message)\n".utf8))
            exit(1)
        }
    }

    static func systemData(_ arguments: [String]) async throws {
        var environment = SystemDataEnvironment(installedAppName: { id in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { FileManager.default.displayName(atPath: $0.path) }
        })
        environment.keptOldCopies = DeveloperStorageRecordStore.liveKeptOldCopies
        var report: SystemDataReport?
        for await event in SystemDataScanner(environment: environment).scan() {
            if case .finished(let finished) = event { report = finished }
        }
        guard let report else { throw ProbeError.usage("system-data: scan produced no report") }
        switch arguments.first {
        case nil, "--json":
            try output(report)
        case "free":
            guard arguments.count == 2, let gigabytes = Double(arguments[1]), gigabytes > 0 else { throw ProbeError.usage("system-data free <GB>") }
            let plan = FreeUpPlanner.plan(items: report.items, targetBytes: Int64(gigabytes * 1_000_000_000))
            let byID = Dictionary(report.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            try output(["target": plan.targetBytes, "selected": plan.selectedBytes, "shortfall": plan.shortfallBytes] as [String: Int64],
                       extra: plan.selectedIDs.compactMap { byID[$0] }.map { "\($0.safety.rawValue)\t\($0.sizeBytes)\t\($0.id)" })
        case "clean":
            let apply = arguments.contains("--apply")
            guard arguments.dropFirst().allSatisfy({ $0 == "--apply" }) else { throw ProbeError.usage("system-data clean [--apply]") }
            let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
            let items = SystemDataAutoClean.eligible(report.items, runningBundleIDs: running)
            let preview = SystemDataRemovalPlanner.preview(items: items, mode: .deletePermanently)
            print(preview.copyText)
            guard apply else { print("\n# dry run: \(items.count) items, \(ByteCountFormatter.string(fromByteCount: preview.totalBytes, countStyle: .file)). Add --apply to remove."); return }
            let remover = SystemDataRemover(runningAppName: { id in
                NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == id }?.localizedName
            })
            let outcomes = await remover.remove(items, mode: .deletePermanently, administratorPrompt: "MacPocket")
            for outcome in outcomes {
                let mark = switch outcome.status { case .removed: "ok  "; case .skipped: "SKIP"; case .failed: "FAIL" }
                print("\(mark) \(outcome.title)\(outcome.error.map { " — \($0)" } ?? "")")
            }
            if outcomes.contains(where: { $0.status == .failed }) { exit(1) }
        default:
            throw ProbeError.usage("system-data [--json] | free <GB> | clean [--apply]")
        }
    }

    static func benchmark(_ arguments: [String]) async throws {
        let usage = "benchmark [cpu|gpu|memory|disk…] [--disk-volume PATH]… [--disk-size MiB, at least 16]"
        var categories = Set<BenchmarkCategory>()
        var volumePaths: [String] = []
        var diskSize = DiskBenchmark.defaultFileSize
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "--disk-volume", "--disk-size":
                guard index + 1 < arguments.count else { throw ProbeError.usage(usage) }
                if argument == "--disk-volume" {
                    volumePaths.append(arguments[index + 1])
                } else {
                    guard let mebibytes = Int64(arguments[index + 1]), (16...(Int64.max >> 20)).contains(mebibytes) else { throw ProbeError.usage(usage) }
                    diskSize = mebibytes << 20
                }
                index += 2
                continue
            default:
                guard let category = BenchmarkCategory(rawValue: argument) else { throw ProbeError.usage(usage) }
                categories.insert(category)
            }
            index += 1
        }
        if categories.isEmpty { categories = Set(BenchmarkCategory.allCases) }
        var plan = BenchmarkPlan(categories: categories)
        if categories.contains(.disk) {
            let available = DiskBenchmarkVolume.available()
            var seen = Set<String>()
            let paths = (volumePaths.isEmpty ? ["/"] : volumePaths).filter { seen.insert($0).inserted }
            let disks = try paths.map { path in
                guard let volume = available.first(where: { $0.path == path }) else {
                    throw ProbeError.usage("No writable local volume at \(path)")
                }
                return DiskBenchmark(volume: volume, fileSizeBytes: diskSize)
            }
            plan.disk = disks.first
            plan.additionalDisks = Array(disks.dropFirst())
        }
        let stop = BenchmarkStop()
        // Ctrl-C and `kill` (SIGTERM, as `timeout` sends) stop the run cleanly, so the disk test removes its file.
        let signals = [SIGINT, SIGTERM].map { number -> DispatchSourceSignal in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number)
            source.setEventHandler { stop.request() }
            source.resume()
            return source
        }
        defer { signals.forEach { $0.cancel() } }
        let result = try await BenchmarkSuite.run(plan, stop: stop) { event in
            switch event {
            case let .started(test): FileHandle.standardError.write(Data("… \(test.rawValue)\n".utf8))
            case let .finished(measurement):
                let iops = measurement.iops.map { String(format: " (%.0f IOPS)", $0) } ?? ""
                FileHandle.standardError.write(Data(String(format: "✓ %@ = %.3f %@%@\n", measurement.test.rawValue, measurement.value,
                                                           measurement.test.unit.rawValue, iops).utf8))
            case let .failed(category, message): FileHandle.standardError.write(Data("✗ \(category.rawValue): \(message)\n".utf8))
            case let .diskStarted(name, index, count): FileHandle.standardError.write(Data("— disk \(index + 1)/\(count): \(name)\n".utf8))
            case .preparing: break
            }
        }
        let scores = BenchmarkScoring.scores(for: result)
        FileHandle.standardError.write(Data(("Scores: " + BenchmarkScoreGroup.allCases.compactMap { group in
            scores.groups[group].map { "\(group.rawValue)=\($0)" }
        }.joined(separator: " ") + (scores.overall.map { " overall=\($0)" } ?? "") + "\n").utf8))
        try output(result)
    }

    static func stress(_ arguments: [String]) async throws {
        let usage = "stress [cpu] [gpu] [memory] [--seconds N]"
        var plan = StressTestPlan(cpu: false, gpu: false, memory: false)
        var index = 0
        while index < arguments.count {
            switch arguments[index] {
            case "cpu": plan.cpu = true
            case "gpu": plan.gpu = true
            case "memory": plan.memory = true
            case "--seconds":
                guard index + 1 < arguments.count, let seconds = Double(arguments[index + 1]), seconds >= 5 else { throw ProbeError.usage(usage) }
                plan.durationSeconds = min(seconds, StressTestPlan.maximumDuration)
                index += 1
            default: throw ProbeError.usage(usage)
            }
            index += 1
        }
        if !plan.hasWorkload { plan.cpu = true }
        let stop = BenchmarkStop()
        let signals = [SIGINT, SIGTERM].map { number -> DispatchSourceSignal in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number)
            source.setEventHandler { stop.request() }
            source.resume()
            return source
        }
        defer { signals.forEach { $0.cancel() } }
        let summary = await StressTestRunner().run(plan, stop: stop) { sample in
            var parts = [String(format: "%5.0fs", sample.elapsed)]
            if let rate = sample.cpuRate { parts.append(String(format: "cpu %.0f rounds/s", rate)) }
            if let rate = sample.gpuTeraflops { parts.append(String(format: "gpu %.2f TFLOPS", rate)) }
            if let rate = sample.memoryGigabytesPerSecond { parts.append(String(format: "mem %.1f GB/s, %d errors", rate, sample.memoryErrors)) }
            FileHandle.standardError.write(Data((parts.joined(separator: "  ") + "\n").utf8))
        }
        func percent(_ value: Double?) -> String { value.map { String(format: "%.1f%%", $0 * 100) } ?? "n/a" }
        switch summary.reason {
        case .memoryPressureAtStart:
            throw ProbeError.usage("macOS is under memory pressure; the memory workload was not started (run without `memory`)")
        case let .failed(message):
            throw ProbeError.usage("stress test could not start: \(message)")
        default: break
        }
        try output(["reason": String(describing: summary.reason), "seconds": String(format: "%.0f", summary.samples.last?.elapsed ?? 0), "samples": String(summary.samples.count),
                    "cpuStability": percent(summary.cpuStability), "gpuStability": percent(summary.gpuStability),
                    "memoryStability": percent(summary.memoryStability), "memoryErrors": String(summary.memoryErrors)])
    }

    static func output(_ value: [String: Int64], extra lines: [String]) throws {
        try output(value)
        for line in lines { print(line) }
    }

    static func fanReport(_ controller: FanController) throws -> [[String: Double]] {
        try (0..<controller.fanCount).map { fan in
            let range = try controller.range(fan: fan)
            return ["fan": Double(fan), "rpm": try controller.actualRPM(fan: fan) ?? -1,
                    "minimum": range.lowerBound, "maximum": range.upperBound]
        }
    }

    static func output<T: Encodable>(_ value: T) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(value)
        FileHandle.standardOutput.write(data)
        FileHandle.standardOutput.write(Data([10]))
    }
}

enum ProbeError: Error, CustomStringConvertible {
    case usage(String)
    var description: String {
        switch self { case .usage(let text): return text }
    }
}

struct ProbeWindow: Encodable {
    let id: String
    let windowID: UInt32?
    let application: String
    let title: String
    let minimized: Bool
    let hidden: Bool
    let otherSpace: Bool
    let display: UInt32?
    let actionable: Bool
}

struct ProbeWindowList: Encodable {
    let accessibility: Bool
    let otherSpacesVisible: Bool
    let partial: Bool
    let windows: [ProbeWindow]
}
