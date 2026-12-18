import CBenchKernels
import CCoreMark
import Metal
import MetalPerformanceShaders
import XCTest
@testable import MacPocketBenchmark
import MacPocketCore

final class CoreMarkReportTests: XCTestCase {
    static let performanceOutput = """
    2K performance run parameters for coremark.
    CoreMark Size    : 666
    Total ticks      : 12724097000
    Total time (secs): 12.724097
    Iterations/Sec   : 31436.416209
    Iterations       : 400000
    Compiler version : Apple LLVM 21.0.0 (clang-2100.4.1.1)
    Compiler flags   : -O3
    Parallel PThreads : 1
    Memory location  : Heap
    seedcrc          : 0xe9f5
    [0]crclist       : 0xe714
    [0]crcmatrix     : 0x1fd7
    [0]crcstate      : 0x8e3a
    [0]crcfinal      : 0x65c5
    Correct operation validated. See README.md for run and reporting rules.
    CoreMark 1.0 : 31436.416209 / Apple LLVM 21.0.0 (clang-2100.4.1.1) -O3 / Heap / 1:PThreads
    """

    func testParsesAValidPerformanceRun() throws {
        let report = try XCTUnwrap(CoreMarkReport.parse(Self.performanceOutput))
        XCTAssertEqual(report.iterationsPerSecond, 31436.416209, accuracy: 0.0001)
        XCTAssertEqual(report.totalSeconds, 12.724097, accuracy: 0.000001)
        XCTAssertEqual(report.iterations, 400_000)
        XCTAssertEqual(report.contexts, 1)
        XCTAssertTrue(report.validated)
        XCTAssertEqual(report.standardLine, "CoreMark 1.0 : 31436.416209 / Apple LLVM 21.0.0 (clang-2100.4.1.1) -O3 / Heap / 1:PThreads")
    }

    func testCRCErrorsMakeTheRunInvalid() throws {
        let output = Self.performanceOutput
            .replacingOccurrences(of: "Correct operation validated.", with: "[0]ERROR! list crc 0x1234 - should be 0xe714\nErrors detected.")
        let report = try XCTUnwrap(CoreMarkReport.parse(output))
        XCTAssertFalse(report.validated)
        XCTAssertEqual(report.crcErrors, ["[0]ERROR! list crc 0x1234 - should be 0xe714"])
    }

    /// Under CoreMark's 10-second rule the CRCs are fine; the reason must say so instead of "validation failed".
    func testARunUnderTenSecondsSaysWhy() throws {
        let short = Self.performanceOutput
            .replacingOccurrences(of: "Correct operation validated. See README.md for run and reporting rules.\n",
                                  with: "ERROR! Must execute for at least 10 secs for a valid result!\nErrors detected\n")
        XCTAssertThrowsError(try CoreMarkRunner.checked(short)) { error in
            guard case let .validationFailed(detail) = error as? BenchmarkError else { return XCTFail("\(error)") }
            XCTAssertTrue(detail.contains("10"), detail)
        }
        XCTAssertNoThrow(try CoreMarkRunner.checked(Self.performanceOutput))
    }

    func testOutputWithoutThroughputIsRejected() {
        XCTAssertNil(CoreMarkReport.parse("list_head structure too big for comparable data!"))
        XCTAssertNil(CoreMarkReport.parse(""))
    }

    /// Runs the vendored CoreMark for real with CoreMark's validation seeds: its CRCs must match the known
    /// values on one context and on several.
    func testVendoredCoreMarkPassesItsOwnValidation() throws {
        XCTAssertNoThrow(try CoreMarkRunner.validate(contexts: 1))
        XCTAssertNoThrow(try CoreMarkRunner.validate(contexts: 4))
        let text = try CoreMarkRunner.run(kind: MACPOCKET_COREMARK_PERFORMANCE, contexts: 2, iterations: 500)
        let report = try XCTUnwrap(CoreMarkReport.parse(text))
        XCTAssertEqual(report.contexts, 2)
        XCTAssertEqual(report.iterations, 1_000, "iterations are reported across all contexts")
        XCTAssertTrue(report.crcErrors.isEmpty)
        XCTAssertFalse(report.validated, "a run under 10 seconds is not a reportable score")
        XCTAssertNil(report.standardLine)
    }
}

final class BenchmarkScoringTests: XCTestCase {
    private func reference(_ test: BenchmarkTestID) throws -> Double { try XCTUnwrap(BenchmarkScoring.references[test]) }

    func testEveryTestHasAMeasuredReference() {
        for test in BenchmarkTestID.allCases {
            let value = BenchmarkScoring.references[test]
            XCTAssertNotNil(value, "\(test) has no reference")
            XCTAssertNotEqual(value, 1, "\(test) still has a placeholder reference")
        }
    }

    func testReferenceScoresOneThousandAndScalesLinearly() throws {
        let test = BenchmarkTestID.coreMarkSingle
        XCTAssertEqual(try XCTUnwrap(BenchmarkScoring.score(BenchmarkMeasurement(test: test, value: try reference(test)))), 1_000, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(BenchmarkScoring.score(BenchmarkMeasurement(test: test, value: 2 * (try reference(test))))), 2_000, accuracy: 0.001)
    }

    func testLowerLatencyScoresHigher() throws {
        let reference = try reference(.memoryLatency)
        let faster = try XCTUnwrap(BenchmarkScoring.score(BenchmarkMeasurement(test: .memoryLatency, value: reference / 2)))
        XCTAssertEqual(faster, 2_000, accuracy: 0.001)
    }

    func testInvalidValuesHaveNoScore() {
        XCTAssertNil(BenchmarkScoring.score(BenchmarkMeasurement(test: .gpuFP32, value: 0)))
        XCTAssertNil(BenchmarkScoring.score(BenchmarkMeasurement(test: .gpuFP32, value: .nan)))
        XCTAssertNil(BenchmarkScoring.score(BenchmarkMeasurement(test: .gpuFP32, value: -3)))
    }

    func testGroupScoreIsTheGeometricMeanOfItsTests() throws {
        let measurements = [
            BenchmarkMeasurement(test: .coreMarkSingle, value: 4 * (try reference(.coreMarkSingle))),
            BenchmarkMeasurement(test: .compressionSingle, value: try reference(.compressionSingle)),
            BenchmarkMeasurement(test: .hashSingle, value: 0.25 * (try reference(.hashSingle))),
        ]
        XCTAssertEqual(BenchmarkScoring.scores(for: measurements).groups[.cpuSingle], 1_000)
    }

    func testOverallNeedsEveryMacGroupButNotDisk() throws {
        let mac = try BenchmarkTestID.allCases.filter { $0.category != .disk }.map {
            BenchmarkMeasurement(test: $0, value: try reference($0))
        }
        let withoutDisk = BenchmarkScoring.scores(for: mac)
        XCTAssertEqual(withoutDisk.overall, 1_000)
        XCTAssertNil(withoutDisk.groups[.disk])

        let slowDisk = try DiskTestProfile.all.flatMap { [$0.read, $0.write] }.map {
            BenchmarkMeasurement(test: $0, value: try reference($0) / 10)
        }
        let withDisk = BenchmarkScoring.scores(for: mac + slowDisk)
        XCTAssertEqual(withDisk.overall, 1_000, "a slow external drive must not change the Mac's overall score")
        XCTAssertEqual(withDisk.groups[.disk], 100)

        let noGPU = BenchmarkScoring.scores(for: mac.filter { $0.test.category != .gpu })
        XCTAssertNil(noGPU.overall)
        XCTAssertNotNil(noGPU.groups[.memory])
    }

    func testDiskIsScoredOnlyWithTheDefaultTestFile() throws {
        let disk = try DiskTestProfile.all.flatMap { [$0.read, $0.write] }.map { BenchmarkMeasurement(test: $0, value: try reference($0)) }
        func result(fileSize: Int64) -> BenchmarkResult {
            BenchmarkResult(date: Date(), suiteVersion: BenchmarkSuite.version, device: BenchmarkHistoryTests.result().device,
                            conditions: BenchmarkHistoryTests.result().conditions, measurements: disk,
                            diskTarget: BenchmarkDiskTarget(volumeName: "HD", volumePath: "/", fileSizeBytes: fileSize), durationSeconds: 1)
        }
        XCTAssertEqual(BenchmarkScoring.scores(for: result(fileSize: DiskBenchmark.defaultFileSize)).groups[.disk], 1_000)
        XCTAssertNil(BenchmarkScoring.scores(for: result(fileSize: 64 << 20)).groups[.disk], "small files land in drive caches")
    }

    func testImprovementIsPositiveWhenBetter() throws {
        XCTAssertEqual(try XCTUnwrap(BenchmarkScoring.improvement(.gpuFP32, value: 11, baseline: 10)), 0.1, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(BenchmarkScoring.improvement(.memoryLatency, value: 50, baseline: 100)), 1, accuracy: 1e-9)
        XCTAssertLessThan(try XCTUnwrap(BenchmarkScoring.improvement(.memoryLatency, value: 200, baseline: 100)), 0)
        XCTAssertNil(BenchmarkScoring.improvement(.gpuFP32, value: 1, baseline: 0))
    }

    func testGeometricMeanAndMedian() throws {
        XCTAssertEqual(try XCTUnwrap(BenchmarkStatistics.geometricMean([1, 100])), 10, accuracy: 1e-9)
        XCTAssertNil(BenchmarkStatistics.geometricMean([0, -1]))
        XCTAssertEqual(BenchmarkStatistics.median([3, 1, 2]), 2)
        XCTAssertEqual(BenchmarkStatistics.median([4, 1, 2, 3]), 2.5)
        XCTAssertNil(BenchmarkStatistics.median([]))
    }
}

final class BenchmarkModelTests: XCTestCase {
    func testEveryTestBelongsToTheCategoryOfItsGroup() {
        for test in BenchmarkTestID.allCases { XCTAssertEqual(test.category, test.scoreGroup.category) }
        XCTAssertEqual(BenchmarkTestID.tests(in: .disk).count, 8)
        XCTAssertEqual(Set(DiskTestProfile.all.flatMap { [$0.read, $0.write] }), Set(BenchmarkTestID.tests(in: .disk)))
    }

    func testDiskProfilesUseCrystalDiskMarkLabels() {
        XCTAssertEqual(DiskTestProfile.all.map(\.label), ["SEQ1M Q8T1", "SEQ1M Q1T1", "RND4K Q32T1", "RND4K Q1T1"])
        XCTAssertEqual(DiskTestProfile.profile(for: .diskRandomQ1Write)?.blockBytes, 4_096)
    }

    func testConditionsThatLowerResultsAreFlagged() {
        let calm = BenchmarkConditions(thermalStateAtStart: "nominal", thermalStateAtEnd: "fair", lowPowerMode: false, powerSource: .adapter)
        XCTAssertFalse(calm.mayLowerResults)
        var battery = calm
        battery.powerSource = .battery
        XCTAssertTrue(battery.mayLowerResults)
        var hot = calm
        hot.thermalStateAtEnd = "serious"
        XCTAssertTrue(hot.mayLowerResults)
        var lowPower = calm
        lowPower.lowPowerMode = true
        XCTAssertTrue(lowPower.mayLowerResults)
    }

    func testDiskWritesAreBounded() {
        let volume = DiskBenchmarkVolume(name: "Test", path: "/", availableBytes: 0, totalBytes: 0, isInternal: true)
        let benchmark = DiskBenchmark(volume: volume, fileSizeBytes: 1 << 30)
        // File + 2× for each sequential write test + 1× for each random write test.
        XCTAssertEqual(benchmark.maximumBytesWritten, (1 + 2 + 2 + 1 + 1) << 30)
        XCTAssertEqual(benchmark.requiredFreeBytes, (1 << 30) + DiskBenchmark.defaultReserveBytes)
    }
}

final class BenchmarkKernelTests: XCTestCase {
    func testPointerChaseFormsOneCycleThroughEverySlot() {
        let count = 1_000, stride = 128
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: count * stride, alignment: 16)
        defer { buffer.deallocate() }
        mp_chase_prepare(buffer, count, stride, 42)
        var visited = Set<Int>()
        var cursor = buffer
        for _ in 0..<count {
            visited.insert((cursor - buffer) / stride)
            cursor = cursor.load(as: UnsafeMutableRawPointer.self)
        }
        XCTAssertEqual(visited.count, count, "every slot is visited once")
        XCTAssertEqual(cursor, buffer, "the walk returns to the start after exactly count steps")
    }

    func testPatternCheckFindsAFlippedWord() {
        var words = [UInt64](repeating: 0, count: 4_096)
        words.withUnsafeMutableBufferPointer { mp_pattern_fill($0.baseAddress, $0.count, 100, 7) }
        XCTAssertEqual(words.withUnsafeBufferPointer { mp_pattern_verify($0.baseAddress, $0.count, 100, 7) }, 0)
        XCTAssertNotEqual(words.withUnsafeBufferPointer { mp_pattern_verify($0.baseAddress, $0.count, 100, 8) }, 0,
                          "another pass expects other values")
        words[1_234] ^= 1 << 17
        XCTAssertEqual(words.withUnsafeBufferPointer { mp_pattern_verify($0.baseAddress, $0.count, 100, 7) }, 1)
    }

    func testChunksCoverTheRangeWithoutOverlap() {
        let chunks = MemoryBenchmark.chunks(count: 1_003, parts: 10)
        XCTAssertEqual(chunks.count, 10)
        XCTAssertEqual(chunks.first?.lowerBound, 0)
        XCTAssertEqual(chunks.last?.upperBound, 1_003)
        for (left, right) in zip(chunks, chunks.dropFirst()) { XCTAssertEqual(left.upperBound, right.lowerBound) }
        XCTAssertEqual(MemoryBenchmark.chunks(count: 3, parts: 8).count, 3)
    }

    func testThreadTeamRunsEveryIndexAndCanBeReused() {
        let team = ThreadTeam(count: 4)
        defer { team.close() }
        for round in 1...3 {
            let slots = ThreadSlots(threads: 4, initial: 0)
            team.run { slots.set($0 + round, for: $0) }
            XCTAssertEqual(slots.all, (0..<4).map { $0 + round })
        }
    }
}

final class BenchmarkWorkloadTests: XCTestCase {
    func testCPUWorkloadsMeasureAndValidate() async throws {
        let benchmark = CPUBenchmark(workloadSeconds: 0.05, chunkBytes: 256 << 10, threads: 2, includesCoreMark: false)
        let results = try await benchmark.run(stop: BenchmarkStop()) { _ in }
        XCTAssertEqual(results.map(\.test), [.compressionSingle, .compressionMulti, .hashSingle, .hashMulti])
        XCTAssertTrue(results.allSatisfy { $0.value > 0 })
    }

    func testCompressionInputIsDeterministicAndCompressible() throws {
        let input = CPUBenchmark.compressibleInput(bytes: 1 << 20)
        XCTAssertEqual(input.count, 1 << 20)
        XCTAssertEqual(input, CPUBenchmark.compressibleInput(bytes: 1 << 20))
        XCTAssertNoThrow(try CPUBenchmark.verifyCompression(input))
    }

    func testMemoryBenchmarkMeasuresEveryKernel() async throws {
        let benchmark = MemoryBenchmark(elementsPerArray: 1 << 16, trials: 3, latencyBytes: 1 << 20, latencySteps: 10_000, threads: 3)
        let results = try await benchmark.run(stop: BenchmarkStop()) { _ in }
        XCTAssertEqual(results.map(\.test), [.memoryCopy, .memoryScale, .memoryAdd, .memoryTriad, .memoryTriadSingle, .memoryLatency])
        XCTAssertTrue(results.allSatisfy { $0.value > 0 && $0.value.isFinite })
    }

    func testStreamValidationRejectsAWrongValue() {
        let count = 2_048
        let arrays = (0..<3).map { _ in UnsafeMutablePointer<Double>.allocate(capacity: count) }
        defer { arrays.forEach { $0.deallocate() } }
        arrays[0].initialize(repeating: 1, count: count)
        arrays[1].initialize(repeating: 2, count: count)
        arrays[2].initialize(repeating: 0, count: count)
        let trials = 2
        for _ in 0..<trials {
            mp_stream_copy(arrays[2], arrays[0], 0, count)
            mp_stream_scale(arrays[1], arrays[2], MemoryBenchmark.scalar, 0, count)
            mp_stream_add(arrays[2], arrays[0], arrays[1], 0, count)
            mp_stream_triad(arrays[0], arrays[1], arrays[2], MemoryBenchmark.scalar, 0, count)
        }
        XCTAssertNoThrow(try MemoryBenchmark.validate(a: arrays[0], b: arrays[1], c: arrays[2], count: count, trials: trials))
        arrays[1][0] += 1
        XCTAssertThrowsError(try MemoryBenchmark.validate(a: arrays[0], b: arrays[1], c: arrays[2], count: count, trials: trials))
    }

    func testStoppingEndsAWorkloadWithCancelled() async {
        let stop = BenchmarkStop()
        stop.request()
        do {
            _ = try await CPUBenchmark(workloadSeconds: 5, chunkBytes: 64 << 10, threads: 1, includesCoreMark: false).run(stop: stop) { _ in }
            XCTFail("expected cancellation")
        } catch {
            XCTAssertEqual(error as? BenchmarkError, .cancelled)
        }
    }

    func testGPUBenchmarkMeasuresAndValidates() async throws {
        let device = MTLCreateSystemDefaultDevice()
        try XCTSkipIf(device == nil || !MPSSupportsMTLDevice(device), "no Metal device with Metal Performance Shaders")
        let benchmark = GPUBenchmark(fmaThreads: 4_096, targetDispatchSeconds: 0.005, bandwidthBytes: 1 << 20, matrixSize: 256, trials: 1)
        let results = try await benchmark.run(stop: BenchmarkStop()) { _ in }
        XCTAssertEqual(results.map(\.test), [.gpuFP32, .gpuFP16, .gpuBandwidth, .gpuMatrix])
        XCTAssertTrue(results.allSatisfy { $0.value > 0 && $0.value.isFinite })
    }
}

final class DiskBenchmarkTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "DiskBenchmarkTests-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func benchmark(reserve: Int64 = 0) -> DiskBenchmark {
        let volume = DiskBenchmarkVolume(name: "Test", path: "/", availableBytes: 0, totalBytes: 0, isInternal: true)
        return DiskBenchmark(volume: volume, fileSizeBytes: 4 << 20, secondsPerTest: 0.05, pauseBetweenTests: 0,
                             reserveBytes: reserve, directoryOverride: directory)
    }

    func testRunsEveryProfileAndRemovesTheTestFile() async throws {
        let events = EventLog()
        let results = try await benchmark().run(stop: BenchmarkStop()) { events.append($0) }
        XCTAssertEqual(results.map(\.test), DiskTestProfile.all.map(\.read) + DiskTestProfile.all.map(\.write))
        XCTAssertTrue(results.allSatisfy { $0.value > 0 })
        XCTAssertTrue(results.filter { !(DiskTestProfile.profile(for: $0.test)?.sequential ?? true) }.allSatisfy { $0.iops != nil })
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appending(path: DiskBenchmark.fileName).path))
        XCTAssertTrue(events.all.contains { if case .preparing(.disk, 1) = $0 { true } else { false } })
    }

    func testCleanupLeavesUnrelatedFilesAlone() async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let unrelated = directory.appending(path: "keep.txt")
        try Data("keep".utf8).write(to: unrelated)
        _ = try await benchmark().run(stop: BenchmarkStop()) { _ in }
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
    }

    func testRefusesWhenTheReserveWouldNotFit() async {
        do {
            _ = try await benchmark(reserve: Int64.max / 4).run(stop: BenchmarkStop()) { _ in }
            XCTFail("expected a free-space error")
        } catch let BenchmarkError.notEnoughDiskSpace(needed, _) {
            XCTAssertEqual(needed, (4 << 20) + Int64.max / 4)
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testStoppingRemovesTheTestFile() async {
        let stop = BenchmarkStop()
        stop.request()
        do {
            _ = try await benchmark().run(stop: stop) { _ in }
            XCTFail("expected cancellation")
        } catch {
            XCTAssertEqual(error as? BenchmarkError, .cancelled)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appending(path: DiskBenchmark.fileName).path))
    }

    func testStartupDiskIsListedFirst() throws {
        let volumes = DiskBenchmarkVolume.available()
        try XCTSkipIf(volumes.isEmpty, "no local volumes visible (sandboxed or virtual runner)")
        XCTAssertEqual(volumes.first?.path, "/")
    }
}

final class BenchmarkSuiteTests: XCTestCase {
    func testResultCarriesDeviceConditionsAndVersion() async throws {
        let plan = BenchmarkPlan(categories: [.memory],
                                 memory: MemoryBenchmark(elementsPerArray: 1 << 14, trials: 2, latencyBytes: 1 << 20, latencySteps: 1_000, threads: 2))
        let result = try await BenchmarkSuite.run(plan, stop: BenchmarkStop()) { _ in }
        XCTAssertEqual(result.suiteVersion, BenchmarkSuite.version)
        XCTAssertEqual(result.categories, [.memory])
        XCTAssertGreaterThan(result.device.memoryBytes, 0)
        XCTAssertFalse(result.device.chip.isEmpty)
        XCTAssertNil(result.diskTarget)
    }

    /// A drive pulled out after it was listed: creating its folder under /Volumes fails with EACCES, which
    /// must not send the person to the privacy settings.
    func testAnUnpluggedDriveIsReportedAsUnavailableNotAsDeniedAccess() throws {
        let volume = DiskBenchmarkVolume(name: "Gone", path: "/Volumes/MacPocket-\(UUID().uuidString)", availableBytes: 10 << 30,
                                         totalBytes: 10 << 30, isInternal: false)
        let disk = DiskBenchmark(volume: volume, fileSizeBytes: 1 << 20, secondsPerTest: 0.01, pauseBetweenTests: 0, reserveBytes: 0)
        XCTAssertThrowsError(try disk.runBlocking(stop: BenchmarkStop()) { _ in }) { error in
            XCTAssertEqual(error as? BenchmarkError, .diskTargetUnavailable("Gone"))
        }
    }

    /// exFAT and FAT32 report 0 for the "important usage" capacity; the plain figure is the free space then.
    func testFreeSpaceTakesTheLargerOfTheTwoReadings() {
        XCTAssertEqual(DiskBenchmark.freeBytes(important: 0, plain: 66_244_608), 66_244_608)
        XCTAssertEqual(DiskBenchmark.freeBytes(important: 80 << 30, plain: 50 << 30), 80 << 30)
        XCTAssertEqual(DiskBenchmark.freeBytes(important: nil, plain: nil), 0)
    }

    func testMemoryPressureFlagsAResult() {
        let calm = BenchmarkConditions(thermalStateAtStart: "nominal", thermalStateAtEnd: "nominal", lowPowerMode: false,
                                       powerSource: .adapter, memoryPressureLevel: 1)
        XCTAssertFalse(calm.mayLowerResults)
        var squeezed = calm
        squeezed.memoryPressureLevel = 2
        XCTAssertTrue(squeezed.underMemoryPressure)
        XCTAssertTrue(squeezed.mayLowerResults)
    }

    /// Results saved before memory pressure was recorded still decode.
    func testConditionsWithoutMemoryPressureDecode() throws {
        let json = #"{"thermalStateAtStart":"nominal","thermalStateAtEnd":"nominal","lowPowerMode":false,"powerSource":"adapter"}"#
        let conditions = try JSONDecoder().decode(BenchmarkConditions.self, from: Data(json.utf8))
        XCTAssertNil(conditions.memoryPressureLevel)
        XCTAssertFalse(conditions.mayLowerResults)
    }

    func testAFailingCategoryIsReportedAndTheOthersStillRun() async throws {
        let volume = DiskBenchmarkVolume(name: "Missing", path: "/nonexistent", availableBytes: 0, totalBytes: 0, isInternal: false)
        let disk = DiskBenchmark(volume: volume, fileSizeBytes: 1 << 20, secondsPerTest: 0.01, pauseBetweenTests: 0, reserveBytes: 0,
                                 directoryOverride: URL(fileURLWithPath: "/nonexistent/MacPocketBenchmark"))
        let plan = BenchmarkPlan(categories: [.memory, .disk],
                                 memory: MemoryBenchmark(elementsPerArray: 1 << 14, trials: 2, latencyBytes: 1 << 20, latencySteps: 1_000, threads: 2),
                                 disk: disk)
        let events = EventLog()
        let result = try await BenchmarkSuite.run(plan, stop: BenchmarkStop()) { events.append($0) }
        XCTAssertEqual(result.categories, [.memory])
        XCTAssertTrue(events.all.contains { if case .failed(.disk, _) = $0 { true } else { false } })
    }

    /// When the first chosen drive fails, the next one that measures becomes the scored drive.
    func testTheFirstDriveThatMeasuresIsTheScoredOne() async throws {
        let missing = DiskBenchmark(volume: DiskBenchmarkVolume(name: "Missing", path: "/nonexistent", availableBytes: 0, totalBytes: 0, isInternal: false),
                                    fileSizeBytes: 1 << 20, secondsPerTest: 0.01, pauseBetweenTests: 0, reserveBytes: 0,
                                    directoryOverride: URL(fileURLWithPath: "/nonexistent/MacPocketBenchmark"))
        let folder = FileManager.default.temporaryDirectory.appending(path: "benchmark-disk-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let working = DiskBenchmark(volume: DiskBenchmarkVolume(name: "Scratch", path: "/", availableBytes: 0, totalBytes: 0, isInternal: true),
                                    fileSizeBytes: 4 << 20, secondsPerTest: 0.05, pauseBetweenTests: 0, reserveBytes: 0, directoryOverride: folder)
        var plan = BenchmarkPlan(categories: [.disk], disk: missing)
        plan.additionalDisks = [working]
        let result = try await BenchmarkSuite.run(plan, stop: BenchmarkStop()) { _ in }
        XCTAssertEqual(result.diskTarget?.volumeName, "Scratch")
        XCTAssertFalse(result.measurements.filter { $0.test.category == .disk }.isEmpty)
        XCTAssertNil(result.additionalDisks)
    }
}

final class BenchmarkHistoryTests: XCTestCase {
    private var url: URL!

    override func setUpWithError() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "benchmark-history-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        url = folder.appending(path: "benchmark-history.json")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    /// A damaged file is moved aside under a name of its own each time and reported once, so a second damaged
    /// file never replaces the first one's copy and the history never restarts silently.
    func testEachDamagedFileIsKeptAsideAndReportedOnce() async throws {
        try Data("{}".utf8).write(to: url)
        let store = BenchmarkHistoryStore(url: url, now: { Date(timeIntervalSince1970: 1_800_000_000) })
        let first = try await store.results()
        XCTAssertEqual(first, [])
        let recovered = await store.takeRecoveredBackup()
        let firstBackup = try XCTUnwrap(recovered)
        XCTAssertEqual(try Data(contentsOf: firstBackup), Data("{}".utf8))
        let none = await store.takeRecoveredBackup()
        XCTAssertNil(none, "reported once")

        try Data("not json".utf8).write(to: url)
        _ = try await BenchmarkHistoryStore(url: url, now: { Date(timeIntervalSince1970: 1_800_000_060) }).results()
        let backups = try FileManager.default.contentsOfDirectory(at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil)
            .filter { $0 != url }
        XCTAssertEqual(backups.count, 2)
        XCTAssertEqual(try Data(contentsOf: firstBackup), Data("{}".utf8), "the first copy is still there")
    }

    static func result(date: Date = Date(), value: Double = 1) -> BenchmarkResult {
        BenchmarkResult(date: date, suiteVersion: BenchmarkSuite.version,
                        device: BenchmarkDevice(modelIdentifier: "Mac14,6", chip: "Apple M1 Max", performanceCores: 8, efficiencyCores: 2,
                                                gpuName: "Apple M1 Max", gpuCores: 24, memoryBytes: 32 << 30, systemVersion: "27.2.0"),
                        conditions: BenchmarkConditions(thermalStateAtStart: "nominal", thermalStateAtEnd: "nominal", lowPowerMode: false,
                                                        powerSource: .adapter),
                        measurements: [BenchmarkMeasurement(test: .gpuFP32, value: value)], diskTarget: nil, durationSeconds: 10)
    }

    func testAddsNewestFirstAndSurvivesReload() async throws {
        let store = BenchmarkHistoryStore(url: url)
        let older = Self.result(date: Date(timeIntervalSince1970: 1_000), value: 1)
        let newer = Self.result(date: Date(timeIntervalSince1970: 2_000), value: 2)
        try await store.add(older)
        try await store.add(newer)
        let reloaded = try await BenchmarkHistoryStore(url: url).results()
        XCTAssertEqual(reloaded.map(\.id), [newer.id, older.id])
        XCTAssertEqual(reloaded.first, newer)
    }

    func testKeepsAtMostTheLimit() async throws {
        let store = BenchmarkHistoryStore(url: url)
        for index in 0..<(BenchmarkHistoryStore.limit + 5) { try await store.add(Self.result(value: Double(index + 1))) }
        let results = try await store.results()
        XCTAssertEqual(results.count, BenchmarkHistoryStore.limit)
        XCTAssertEqual(results.first?.measurements.first?.value, Double(BenchmarkHistoryStore.limit + 5))
    }

    func testRemoveAndClear() async throws {
        let store = BenchmarkHistoryStore(url: url)
        let first = Self.result(), second = Self.result()
        try await store.add(first)
        try await store.add(second)
        let remaining = try await store.remove(first.id)
        XCTAssertEqual(remaining.map(\.id), [second.id])
        try await store.clear()
        let cleared = try await BenchmarkHistoryStore(url: url).results()
        XCTAssertTrue(cleared.isEmpty)
    }

    func testAnUnreadableEntryIsSkippedNotTheWholeHistory() async throws {
        let good = Self.result()
        let goodJSON = String(decoding: try BenchmarkHistoryStore.encoder.encode(good), as: UTF8.self)
        let future = goodJSON.replacingOccurrences(of: "\"gpuFP32\"", with: "\"quantumFlux\"")
        try Data("[\(future),\(goodJSON)]".utf8).write(to: url)
        let store = BenchmarkHistoryStore(url: url)
        let results = try await store.results()
        XCTAssertEqual(results.map(\.id), [good.id])
        // Writing keeps the entry this version can't read, for a newer version to find again.
        let added = Self.result()
        try await store.add(added)
        let raw = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        XCTAssertTrue(raw.contains("quantumFlux"))
        let reloaded = try await BenchmarkHistoryStore(url: url).results()
        XCTAssertEqual(reloaded.map(\.id), [added.id, good.id])
        try await store.clear()
        XCTAssertFalse(String(decoding: try Data(contentsOf: url), as: UTF8.self).contains("quantumFlux"), "clearing removes everything")
    }

    /// A newer version's entry keeps its place by date when this version writes the file, and counts toward the limit.
    func testAnUnreadableEntryKeepsItsPlaceByDate() async throws {
        let older = Self.result(date: Date(timeIntervalSince1970: 1_000_000))
        let newerUnreadable = Self.result(date: Date(timeIntervalSince1970: 2_000_000))
        let olderJSON = String(decoding: try BenchmarkHistoryStore.encoder.encode(older), as: UTF8.self)
        let futureJSON = String(decoding: try BenchmarkHistoryStore.encoder.encode(newerUnreadable), as: UTF8.self)
            .replacingOccurrences(of: "\"gpuFP32\"", with: "\"quantumFlux\"")
        try Data("[\(futureJSON),\(olderJSON)]".utf8).write(to: url)
        let added = Self.result(date: Date(timeIntervalSince1970: 3_000_000))
        try await BenchmarkHistoryStore(url: url).add(added)
        let entries = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
        XCTAssertEqual(entries.compactMap { $0["id"] as? String },
                       [added.id.uuidString, newerUnreadable.id.uuidString, older.id.uuidString], "newest first, wherever each came from")
    }

    /// Fields a newer version added survive this version rewriting the history.
    func testFieldsThisVersionDoesNotKnowSurviveARewrite() async throws {
        let existing = Self.result(date: Date(timeIntervalSince1970: 1_000_000))
        var object = try XCTUnwrap(try JSONSerialization.jsonObject(with: BenchmarkHistoryStore.encoder.encode(existing)) as? [String: Any])
        object["addedByANewerVersion"] = ["note": "kept"]
        try JSONSerialization.data(withJSONObject: [object]).write(to: url)
        try await BenchmarkHistoryStore(url: url).add(Self.result())
        let raw = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        XCTAssertTrue(raw.contains("addedByANewerVersion"))
    }

    func testACorruptFileIsMovedAsideAndHistoryRestarts() async throws {
        try Data("not json".utf8).write(to: url)
        let store = BenchmarkHistoryStore(url: url)
        let results = try await store.results()
        XCTAssertTrue(results.isEmpty)
        let recovered = await store.takeRecoveredBackup()
        let backup = try XCTUnwrap(recovered)
        XCTAssertEqual(try Data(contentsOf: backup), Data("not json".utf8))
    }

    func testExportIsReadableJSON() throws {
        let data = try Self.result().exportJSON()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertNoThrow(try decoder.decode(BenchmarkResult.self, from: data))
    }
}

final class StressTestTests: XCTestCase {
    func testStabilityIsTheSlowestWindowOverTheFastest() throws {
        let steady = Array(repeating: 100.0, count: 40)
        XCTAssertEqual(try XCTUnwrap(StressAnalysis.stability(steady)), 1, accuracy: 1e-9)
        // Warm-up seconds are ignored, then three 10 s windows at 100, 100 and 80.
        let throttling = Array(repeating: 1.0, count: 3) + Array(repeating: 100.0, count: 20) + Array(repeating: 80.0, count: 10)
        XCTAssertEqual(try XCTUnwrap(StressAnalysis.stability(throttling)), 0.8, accuracy: 1e-9)
    }

    func testStabilityNeedsThreeWindows() {
        XCTAssertNil(StressAnalysis.stability(Array(repeating: 100.0, count: 25)))
        XCTAssertNil(StressAnalysis.stability([]))
    }

    func testSafetyStops() {
        XCTAssertEqual(StressAnalysis.safetyStop(thermalState: "critical", memoryPressureLevel: 1, memoryWorkload: false, onBattery: false, batteryPercent: nil),
                       .thermalCritical)
        XCTAssertNil(StressAnalysis.safetyStop(thermalState: "serious", memoryPressureLevel: 1, memoryWorkload: true, onBattery: false, batteryPercent: nil))
        XCTAssertEqual(StressAnalysis.safetyStop(thermalState: "nominal", memoryPressureLevel: 2, memoryWorkload: true, onBattery: false, batteryPercent: nil),
                       .memoryPressure, "warning stops the memory workload before macOS swaps")
        XCTAssertNil(StressAnalysis.safetyStop(thermalState: "nominal", memoryPressureLevel: 2, memoryWorkload: false, onBattery: false, batteryPercent: nil))
        XCTAssertEqual(StressAnalysis.safetyStop(thermalState: "nominal", memoryPressureLevel: 4, memoryWorkload: false, onBattery: false, batteryPercent: nil),
                       .memoryPressure)
        XCTAssertEqual(StressAnalysis.safetyStop(thermalState: "nominal", memoryPressureLevel: 1, memoryWorkload: false, onBattery: true, batteryPercent: 9),
                       .lowBattery)
        XCTAssertNil(StressAnalysis.safetyStop(thermalState: "nominal", memoryPressureLevel: 1, memoryWorkload: false, onBattery: false, batteryPercent: 5))
    }

    func testMemoryWorkloadNeedsNormalPressureToStart() {
        XCTAssertTrue(StressAnalysis.memoryWorkloadAllowed(pressureLevel: 1))
        XCTAssertTrue(StressAnalysis.memoryWorkloadAllowed(pressureLevel: nil))
        XCTAssertFalse(StressAnalysis.memoryWorkloadAllowed(pressureLevel: 2))
        XCTAssertFalse(StressAnalysis.memoryWorkloadAllowed(pressureLevel: 4))
    }

    func testMemoryBudgetStaysWithinHalfOfFreeMemory() {
        let physical: UInt64 = 16 << 30
        XCTAssertEqual(StressAnalysis.memoryBudget(requested: 4 << 30, physicalMemory: physical, usedPercent: 25), 4 << 30)
        XCTAssertEqual(StressAnalysis.memoryBudget(requested: 8 << 30, physicalMemory: physical, usedPercent: 75), 2 << 30)
        XCTAssertNil(StressAnalysis.memoryBudget(requested: 8 << 30, physicalMemory: physical, usedPercent: 99.5),
                     "half of 0.5 % free is under the minimum")
        XCTAssertNil(StressAnalysis.memoryBudget(requested: 8 << 30, physicalMemory: physical, usedPercent: nil))
    }

    func testPlanClampsDurationAndMemory() {
        let plan = StressTestPlan(durationSeconds: 10 * 60 * 60, memoryBytes: 1)
        XCTAssertEqual(plan.durationSeconds, StressTestPlan.maximumDuration)
        XCTAssertEqual(plan.memoryBytes, 64 << 20)
        XCTAssertEqual(StressTestPlan.defaultMemoryBytes(physicalMemory: 8 << 30), 2 << 30)
        XCTAssertEqual(StressTestPlan.defaultMemoryBytes(physicalMemory: 64 << 30), 8 << 30)
        XCTAssertFalse(StressTestPlan(cpu: false, gpu: false, memory: false).hasWorkload)
    }

    /// One runner, two runs: the second must measure, not inherit the first run's stop request — also when
    /// a stop for the first run arrives after it ended.
    func testARunnerCanRunAgainAfterBeingStopped() async {
        let runner = StressTestRunner()
        let plan = StressTestPlan(cpu: true, durationSeconds: 30, cpuThreads: 1)
        for _ in 0..<2 {
            let stop = BenchmarkStop()
            let summary = await runner.run(plan, stop: stop) { _ in stop.request() }
            stop.request()
            XCTAssertEqual(summary.reason, .stoppedByUser)
            XCTAssertEqual(summary.samples.count, 1)
            XCTAssertGreaterThan(summary.samples.first?.cpuRate ?? 0, 0)
        }
    }

    /// Errors the pattern check finds after the last whole-second sample still count.
    func testSummaryKeepsMemoryErrorsFoundAfterTheLastSample() {
        let sample = StressSample(elapsed: 1, cpuRate: nil, gpuTeraflops: nil, memoryGigabytesPerSecond: 10, memoryErrors: 0)
        XCTAssertEqual(StressSummary(samples: [sample], reason: .stoppedByUser, memoryErrors: 2).memoryErrors, 2)
        XCTAssertEqual(StressSummary(samples: [sample], reason: .stoppedByUser).memoryErrors, 0)
    }

    /// Stopping mid-second must not add a partial second, whose low rate would read as throttling.
    func testAStopMidSecondAddsNoPartialSample() async {
        let stop = BenchmarkStop()
        // Stop half a second after the first sample, wherever the wall clock is.
        let summary = await StressTestRunner().run(StressTestPlan(cpu: true, durationSeconds: 30, cpuThreads: 1), stop: stop) { _ in
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { stop.request() }
        }
        XCTAssertEqual(summary.reason, .stoppedByUser)
        XCTAssertEqual(summary.samples.count, 1, "only the full first second is kept")
    }

    func testMemoryWorkloadFindsNoErrorsOnHealthyMemory() async throws {
        try XCTSkipUnless(StressAnalysis.memoryWorkloadAllowed(pressureLevel: SystemMonitor.memoryPressure().level),
                          "macOS is under memory pressure; the memory workload refuses to start")
        let stop = BenchmarkStop()
        let plan = StressTestPlan(cpu: false, memory: true, durationSeconds: 30, memoryBytes: 64 << 20)
        let summary = await StressTestRunner().run(plan, stop: stop) { _ in stop.request() }
        XCTAssertEqual(summary.memoryErrors, 0)
        XCTAssertGreaterThan(summary.samples.first?.memoryGigabytesPerSecond ?? 0, 0)
    }
}

/// Collects progress events from background threads.
private final class EventLog: @unchecked Sendable {
    // Safe: every access goes through the lock.
    private let lock = NSLock()
    private var events: [BenchmarkProgressEvent] = []
    func append(_ event: BenchmarkProgressEvent) { lock.withLock { events.append(event) } }
    var all: [BenchmarkProgressEvent] { lock.withLock { events } }
}

final class DiskConnectionTests: XCTestCase {
    /// The registry path of a WD_BLACK SN850X (PCIe 4.0) in a SanDisk PRO-G40 (Thunderbolt 3, PCIe 3.0
    /// bridge), recorded on a Mac Studio: media → controller → drive → enclosure bridge → tunnel ports.
    private var thunderboltChain: [[String: Any]] {
        [
            ["name": "WD_BLACK SN850XE 2000GB Media", "isPCIDevice": false, "isUSBDevice": false],
            ["name": "IONVMeBlockStorageDevice", "isPCIDevice": false, "isUSBDevice": false,
             "Protocol Characteristics": ["Physical Interconnect": "PCI-Express", "Physical Interconnect Location": "External"]],
            ["name": "IONVMeController", "isPCIDevice": false, "isUSBDevice": false, "Model Number": "WD_BLACK SN850XE 2000GB   "],
            ["name": "pci15b7,5030", "isPCIDevice": true, "isUSBDevice": false,
             "IOPCIExpressLinkCapabilities": NSNumber(value: 4_585_540), "IOPCIExpressLinkStatus": NSNumber(value: 4_163)],
            ["name": "pci-bridge", "isPCIDevice": true, "isUSBDevice": false,
             "IOPCIExpressLinkCapabilities": NSNumber(value: 0x43), "IOPCIExpressLinkStatus": NSNumber(value: 0x43)],
            ["name": "pci-bridge", "isPCIDevice": true, "isUSBDevice": false,
             "IOPCIExpressLinkCapabilities": NSNumber(value: 0x43), "IOPCIExpressLinkStatus": NSNumber(value: 0x41)],
            ["name": "pcic2-bridge", "isPCIDevice": true, "isUSBDevice": false,
             "IOPCIExpressLinkCapabilities": NSNumber(value: 0x101), "IOPCIExpressLinkStatus": NSNumber(value: 0x3FF)],
            ["name": "apciec2", "isPCIDevice": false, "isUSBDevice": false],
        ]
    }

    func testDecodesLinkRegisters() throws {
        let capable = try XCTUnwrap(DiskConnection.PCIeLink(register: 4_585_540))
        XCTAssertEqual(capable, DiskConnection.PCIeLink(generation: 4, lanes: 4))
        XCTAssertEqual(DiskConnection.PCIeLink(register: 4_163), DiskConnection.PCIeLink(generation: 3, lanes: 4))
        XCTAssertNil(DiskConnection.PCIeLink(register: 0x3FF), "tunnel placeholders are not real links")
        XCTAssertEqual(capable.label, "PCIe 4.0 ×4")
        XCTAssertEqual(DiskConnection.PCIeLink(generation: 3, lanes: 4).bytesPerSecond, 3.938e9, accuracy: 1e7)
        XCTAssertEqual(capable.bytesPerSecond, 7.877e9, accuracy: 1e7)
    }

    func testThunderboltEnclosureThatHoldsBackAFasterDrive() throws {
        var (connection, controller) = try XCTUnwrap(DiskConnection.analyze(chain: thunderboltChain))
        XCTAssertEqual(controller, 2, "the PCIe tunnel controller names its Thunderbolt controller")
        XCTAssertEqual(connection.bus, .pcie)
        XCTAssertTrue(connection.isExternal)
        XCTAssertEqual(connection.deviceModel, "WD_BLACK SN850XE 2000GB")
        XCTAssertEqual(connection.deviceMaximumLink, DiskConnection.PCIeLink(generation: 4, lanes: 4))
        XCTAssertEqual(connection.negotiatedLink, DiskConnection.PCIeLink(generation: 3, lanes: 4))
        XCTAssertEqual(connection.slotMaximumLink, DiskConnection.PCIeLink(generation: 3, lanes: 4), "the enclosure's bridge is PCIe 3.0")
        connection.thunderbolt = DiskConnection.ThunderboltGeneration(version: 0x10)
        XCTAssertEqual(connection.thunderbolt, .thunderbolt3)
        let ceiling = try XCTUnwrap(connection.ceiling)
        XCTAssertEqual(ceiling.bytesPerSecond, 3.938e9, accuracy: 1e7)
        XCTAssertEqual(ceiling.limit, .pcieLink(running: DiskConnection.PCIeLink(generation: 3, lanes: 4),
                                                capable: DiskConnection.PCIeLink(generation: 4, lanes: 4)))
    }

    func testThunderboltTunnelLimitsAFullSpeedDrive() throws {
        var connection = DiskConnection(bus: .pcie, isExternal: true, deviceMaximumLink: .init(generation: 4, lanes: 4),
                                        negotiatedLink: .init(generation: 4, lanes: 4), thunderbolt: .usb4)
        XCTAssertEqual(connection.ceiling?.limit, .thunderboltTunnel(.usb4))
        XCTAssertEqual(try XCTUnwrap(connection.ceiling).bytesPerSecond, 4e9, accuracy: 1)
        connection.thunderbolt = .thunderbolt5
        XCTAssertNil(connection.ceiling, "Thunderbolt 5 carries a PCIe 4.0 ×4 drive at full speed")
        XCTAssertEqual(try XCTUnwrap(connection.linkBytesPerSecond), 7.877e9, accuracy: 1e7)
    }

    /// A USB drive in a Thunderbolt dock: the dock's USB controller is a PCIe device further up the path,
    /// and its link must not be reported as the drive's.
    func testAUSBDriveBehindADockGetsNoPCIeLink() throws {
        let chain: [[String: Any]] = [
            ["name": "Media", "isPCIDevice": false, "isUSBDevice": false,
             "Protocol Characteristics": ["Physical Interconnect": "USB", "Physical Interconnect Location": "External"]],
            ["name": "IOUSBHostDevice", "isPCIDevice": false, "isUSBDevice": true, "UsbLinkSpeed": NSNumber(value: 5_000_000_000.0)],
            ["name": "pci1b21,2142", "isPCIDevice": true, "isUSBDevice": false,
             "IOPCIExpressLinkCapabilities": NSNumber(value: 0x43), "IOPCIExpressLinkStatus": NSNumber(value: 0x42)],
        ]
        let connection = try XCTUnwrap(DiskConnection.analyze(chain: chain)).connection
        XCTAssertEqual(connection.bus, .usb)
        XCTAssertNil(connection.negotiatedLink)
        XCTAssertNil(connection.deviceMaximumLink)
        XCTAssertEqual(connection.ceiling?.limit, .usb(bitsPerSecond: 5e9))
    }

    func testUSBBridgeLimitsTheDrive() throws {
        let chain: [[String: Any]] = [
            ["name": "Media", "isPCIDevice": false, "isUSBDevice": false,
             "Protocol Characteristics": ["Physical Interconnect": "USB", "Physical Interconnect Location": "External"],
             "Device Characteristics": ["Product Name": "Portable SSD "]],
            ["name": "IOUSBHostDevice", "isPCIDevice": false, "isUSBDevice": true, "UsbLinkSpeed": NSNumber(value: 10_000_000_000.0),
             "USB Product Name": "Samsung T7"],
        ]
        let connection = try XCTUnwrap(DiskConnection.analyze(chain: chain)).connection
        XCTAssertEqual(connection.bus, .usb)
        XCTAssertEqual(connection.deviceModel, "Portable SSD")
        XCTAssertEqual(connection.enclosureName, "Samsung T7")
        XCTAssertEqual(try XCTUnwrap(connection.ceiling).bytesPerSecond, 1.212e9, accuracy: 1e7)
        XCTAssertEqual(connection.ceiling?.limit, .usb(bitsPerSecond: 10e9))
    }

    func testInternalAppleSSDHasNoExternalLimit() throws {
        let chain: [[String: Any]] = [
            ["name": "Media", "isPCIDevice": false, "isUSBDevice": false,
             "Protocol Characteristics": ["Physical Interconnect": "Apple Fabric", "Physical Interconnect Location": "Internal"]],
            ["name": "AppleANS3NVMeController", "isPCIDevice": false, "isUSBDevice": false, "Model Number": "APPLE SSD AP0512R"],
        ]
        let (connection, controller) = try XCTUnwrap(DiskConnection.analyze(chain: chain))
        XCTAssertEqual(connection.bus, .appleFabric)
        XCTAssertFalse(connection.isExternal)
        XCTAssertNil(controller)
        XCTAssertNil(connection.ceiling)
        XCTAssertNil(connection.linkBytesPerSecond)
    }

    func testAChainWithoutProtocolInformationIsNotADrive() {
        XCTAssertNil(DiskConnection.analyze(chain: [["name": "IOResources"]]))
    }

    func testReadsTheStartupDisk() throws {
        XCTAssertNil(DiskConnection.read(volumePath: "/nonexistent-\(UUID().uuidString)"))
        // Virtual machines (CI) may publish no protocol characteristics for their boot disk.
        let connection = try XCTUnwrap(DiskConnection.read(volumePath: "/") ?? nil, "startup disk not described by this machine")
        XCTAssertFalse(connection.isExternal)
    }

    func testUtilizationAgainstTheLink() throws {
        let target = BenchmarkDiskTarget(volumeName: "EXT", volumePath: "/Volumes/EXT", fileSizeBytes: 1 << 30,
                                         connection: DiskConnection(bus: .pcie, isExternal: true, deviceMaximumLink: .init(generation: 4, lanes: 4),
                                                                    negotiatedLink: .init(generation: 3, lanes: 4)))
        XCTAssertEqual(try XCTUnwrap(target.linkUtilization(sequentialReadMegabytesPerSecond: 3_150)), 0.8, accuracy: 0.01)
        XCTAssertNil(BenchmarkDiskTarget(volumeName: "HD", volumePath: "/", fileSizeBytes: 1 << 30).linkUtilization(sequentialReadMegabytesPerSecond: 5_000))
    }
}

/// Which disks a run measures, from the saved choice and the disks attached now.
final class DiskBenchmarkSelectionTests: XCTestCase {
    private let startup = DiskBenchmarkVolume(name: "Macintosh HD", path: "/", availableBytes: 0, totalBytes: 0, isInternal: true)
    private let external = DiskBenchmarkVolume(name: "T7", path: "/Volumes/T7", availableBytes: 0, totalBytes: 0, isInternal: false)

    func testTheChosenDisksThatArePresentAreMeasuredInListOrder() {
        XCTAssertEqual(DiskBenchmarkVolume.measured(chosen: ["/Volumes/T7", "/"], in: [startup, external]), [startup, external])
        XCTAssertEqual(DiskBenchmarkVolume.measured(chosen: ["/Volumes/T7"], in: [startup, external]), [external])
    }

    func testWithNoChosenDiskPresentTheStartupDiskStandsIn() {
        XCTAssertEqual(DiskBenchmarkVolume.measured(chosen: ["/Volumes/T7"], in: [startup]), [startup])
        XCTAssertEqual(DiskBenchmarkVolume.measured(chosen: [], in: [startup, external]), [], "every disk turned off by hand")
        XCTAssertEqual(DiskBenchmarkVolume.measured(chosen: ["/Volumes/T7"], in: []), [])
    }

    /// The stand-in startup disk is ticked on screen while the saved choice is an unplugged drive; unticking it must work.
    func testUntickingTheStandInReplacesTheSavedChoice() {
        let choice = DiskBenchmarkVolume.choice(afterSetting: startup, to: false, chosen: ["/Volumes/Gone"], in: [startup])
        XCTAssertEqual(choice, [])
        XCTAssertEqual(DiskBenchmarkVolume.measured(chosen: choice, in: [startup]), [])
    }

    func testTickingAnotherDiskKeepsTheStandInTicked() {
        let choice = DiskBenchmarkVolume.choice(afterSetting: external, to: true, chosen: ["/Volumes/Gone"], in: [startup, external])
        XCTAssertEqual(choice, ["/", "/Volumes/T7"])
    }

    func testTogglingWithAPresentChoiceChangesOnlyThatDisk() {
        XCTAssertEqual(DiskBenchmarkVolume.choice(afterSetting: startup, to: true, chosen: ["/Volumes/T7"], in: [startup, external]),
                       ["/", "/Volumes/T7"])
        XCTAssertEqual(DiskBenchmarkVolume.choice(afterSetting: external, to: false, chosen: ["/", "/Volumes/T7"], in: [startup, external]), ["/"])
    }
}
