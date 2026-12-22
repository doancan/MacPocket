import Foundation
import Testing
@testable import MacPocketCore

private let home = "/Users/person"
private let mountPath = "/Volumes/Work"
private let volumeUUID = "9223A601-0000-0000-0000-000000000001"

private func volume(_ path: String = mountPath, uuid: String? = volumeUUID, local: Bool = true, internal isInternal: Bool = false,
                    readOnly: Bool = false, timeMachine: Bool = false, fileSystem: String = "apfs", diskImage: Bool = false,
                    available: Int64? = 1_000_000_000_000) -> SystemDataExternalVolumes.Volume {
    .init(url: URL(fileURLWithPath: path), isLocal: local, isInternal: isInternal, isReadOnly: readOnly, isRootFileSystem: false,
          isTimeMachineDestination: timeMachine, uuid: uuid, fileSystem: fileSystem, isDiskImage: diskImage,
          availableBytes: available)
}

private func entry(_ tool: DeveloperStorageTool, original: String? = nil, phase: DeveloperStorageEntry.Phase = .active,
                   applied: String? = nil) -> DeveloperStorageEntry {
    let relative = DeveloperStorageVolumes.relativePath(for: tool)
    return DeveloperStorageEntry(tool: tool, originalValue: original, originalLocation: original ?? "/default", relativePath: relative,
                                 appliedValue: applied ?? mountPath + "/" + relative, phase: phase, dataCopied: false,
                                 movedAt: Date(timeIntervalSince1970: 1_000))
}

private func record(_ entries: DeveloperStorageEntry...) -> DeveloperStorageRecord {
    DeveloperStorageRecord(volumeUUID: volumeUUID, volumeName: "Work", entries: entries)
}

@Suite struct DeveloperStorageToolTests {
    @Test func everyToolExceptDockerHasItsOwnSetting() {
        for tool in DeveloperStorageTool.allCases where tool != .docker {
            #expect(tool.setting != .guided, "\(tool) must be moved through a setting")
        }
        #expect(DeveloperStorageTool.docker.setting == .guided)
        #expect(DeveloperStorageTool.xcodeDerivedData.setting == .preference(domain: "com.apple.dt.Xcode", key: "IDECustomDerivedDataLocation"))
        #expect(DeveloperStorageTool.xcodeArchives.setting == .preference(domain: "com.apple.dt.Xcode", key: "IDECustomDistributionArchivesLocation"))
        #expect(DeveloperStorageTool.goModuleCache.setting == .goEnvironment("GOMODCACHE"))
        #expect(DeveloperStorageTool.npmCache.setting == .npmConfig("cache"))
        #expect(DeveloperStorageTool.huggingFaceHub.setting == .environment("HF_HUB_CACHE"))
    }

    @Test func xcodeBuildServicesLeftRunningAfterXcodeQuitsDoNotBlockAMove() {
        for tool in [DeveloperStorageTool.xcodeDerivedData, .xcodeArchives, .xcodeCompilationCache] {
            #expect(tool.ownerProcessNames == ["Xcode", "xcodebuild"])
        }
    }

    @Test func folderNamesAreUnique() {
        let names = DeveloperStorageTool.allCases.map(\.folderName)
        #expect(Set(names).count == names.count)
    }

    @Test func archivesAndModelsAreNeverSwitchedWithoutCopying() {
        for tool: DeveloperStorageTool in [.xcodeArchives, .ollamaModels, .huggingFaceHub, .gradleUserHome, .goModuleCache] {
            #expect(!tool.isRebuildable)
        }
        #expect(DeveloperStorageTool.xcodeDerivedData.isRebuildable)
    }

    @Test func defaultsFollowTheToolsOwnEnvironmentVariables() {
        let plain = DeveloperStorageContext(home: home)
        #expect(DeveloperStorageTool.goModuleCache.defaultLocation(plain) == "/Users/person/go/pkg/mod")
        #expect(DeveloperStorageTool.huggingFaceHub.defaultLocation(plain) == "/Users/person/.cache/huggingface/hub")
        #expect(DeveloperStorageTool.torchHome.defaultLocation(plain) == "/Users/person/.cache/torch")

        let custom = DeveloperStorageContext(home: home, environment: ["GOPATH": "/src/go:/other", "HF_HOME": "/models/hf", "XDG_CACHE_HOME": "/c"])
        #expect(DeveloperStorageTool.goModuleCache.defaultLocation(custom) == "/src/go/pkg/mod")
        #expect(DeveloperStorageTool.huggingFaceHub.defaultLocation(custom) == "/models/hf/hub")
        #expect(DeveloperStorageTool.torchHome.defaultLocation(custom) == "/c/torch")
    }

    @Test func moduleCacheFollowsAGoPathSavedWithGoEnvWrite() {
        let saved = DeveloperStorageContext(home: home, goEnvironmentPath: "/Volumes/Work/go:/other")
        #expect(DeveloperStorageTool.goModuleCache.defaultLocation(saved) == "/Volumes/Work/go/pkg/mod")
        #expect(saved.currentLocation(of: .goModuleCache) == "/Volumes/Work/go/pkg/mod")

        let exported = DeveloperStorageContext(home: home, environment: ["GOPATH": "/src/go"], goEnvironmentPath: "/Volumes/Work/go")
        #expect(DeveloperStorageTool.goModuleCache.defaultLocation(exported) == "/src/go/pkg/mod", "the environment wins over Go's file, as in Go")

        for relative in ["~/go", "rel/go"] {
            let context = DeveloperStorageContext(home: home, goEnvironmentPath: relative)
            #expect(DeveloperStorageTool.goModuleCache.defaultLocation(context) == "/Users/person/go/pkg/mod", "\(relative) is not a GOPATH Go accepts")
        }
        let relativeEnvironment = DeveloperStorageContext(home: home, environment: ["GOPATH": "rel/go"], goEnvironmentPath: "/Volumes/Work/go")
        #expect(DeveloperStorageTool.goModuleCache.defaultLocation(relativeEnvironment) == "/Volumes/Work/go/pkg/mod")

        let empty = DeveloperStorageContext(home: home, goEnvironmentPath: "")
        #expect(DeveloperStorageTool.goModuleCache.defaultLocation(empty) == "/Users/person/go/pkg/mod")
    }

    @Test func compilationCacheDefaultsToInsideDerivedData() {
        let moved = DeveloperStorageContext(home: home, currentValues: [.xcodeDerivedData: "/Volumes/Work/DD"])
        #expect(DeveloperStorageTool.xcodeCompilationCache.defaultLocation(moved) == "/Volumes/Work/DD/CompilationCache.noindex")
        #expect(moved.currentLocation(of: .xcodeDerivedData) == "/Volumes/Work/DD")
        #expect(moved.currentLocation(of: .xcodeArchives) == "/Users/person/Library/Developer/Xcode/Archives")
    }

    @Test func gradleKeepsItsConfigurationWhenTheOldCopyIsDeleted() {
        let subpaths = DeveloperStorageTool.gradleUserHome.oldCopyRemovableSubpaths ?? []
        #expect(subpaths.contains("caches"))
        #expect(!subpaths.contains("gradle.properties"))
        #expect(!subpaths.contains("init.d"))
        #expect(DeveloperStorageTool.xcodeArchives.oldCopyRemovableSubpaths == nil)
    }
}

@Suite struct DeveloperStorageVolumeTests {
    @Test func onlyLocalExternalWritableAPFSDrivesQualify() {
        #expect(DeveloperStorageVolumes.problem(with: volume()) == nil)
        #expect(DeveloperStorageVolumes.problem(with: volume(local: false)) == .network)
        #expect(DeveloperStorageVolumes.problem(with: volume(internal: true)) == .internalDisk)
        #expect(DeveloperStorageVolumes.problem(with: volume("/System/Volumes/Data")) == .internalDisk)
        #expect(DeveloperStorageVolumes.problem(with: volume(readOnly: true)) == .readOnly)
        #expect(DeveloperStorageVolumes.problem(with: volume(timeMachine: true)) == .timeMachine)
        #expect(DeveloperStorageVolumes.problem(with: volume(diskImage: true)) == .diskImage)
        #expect(DeveloperStorageVolumes.problem(with: volume(fileSystem: "exfat")) == .fileSystem("exfat"))
        #expect(DeveloperStorageVolumes.problem(with: volume(fileSystem: "msdos")) == .fileSystem("msdos"))
        #expect(DeveloperStorageVolumes.problem(with: volume(fileSystem: "hfs")) == .fileSystem("hfs"))
        #expect(DeveloperStorageVolumes.problem(with: volume(uuid: nil)) == .noIdentifier)
    }

    @Test func refusalsExplainThemselvesInPlainWords() {
        let exFAT = DeveloperStorageVolumeProblem.fileSystem("exfat").explanation
        #expect(exFAT.contains("exFAT"))
        #expect(exFAT.contains("APFS"))
    }

    @Test func pickerListsExternalDrivesButNotDiskImagesOrTheMacsOwnDisk() {
        let listed = DeveloperStorageVolumes.candidates([volume("/Volumes/B Drive"), volume("/Volumes/A Drive", fileSystem: "exfat"),
                                                         volume("/Volumes/Sim", diskImage: true), volume("/", internal: true)])
        #expect(listed.map(\.url.path) == ["/Volumes/A Drive", "/Volumes/B Drive"])
    }

    @Test func freeSpaceMustBeTwiceTheCopy() {
        #expect(DeveloperStorageVolumes.hasRoom(availableBytes: 200, toCopy: 100))
        #expect(!DeveloperStorageVolumes.hasRoom(availableBytes: 199, toCopy: 100))
        #expect(DeveloperStorageVolumes.hasRoom(availableBytes: nil, toCopy: 0), "switching copies nothing")
        #expect(!DeveloperStorageVolumes.hasRoom(availableBytes: nil, toCopy: 1), "unknown free space is not room")
    }

    @Test func slowDrivesAreRecognised() {
        #expect(DeveloperStorageVolumes.speed(bytesPerSecond: 120_000_000) == .slow)
        #expect(DeveloperStorageVolumes.speed(bytesPerSecond: 2_500_000_000) == .fast)
        #expect(DeveloperStorageVolumes.speed(bytesPerSecond: nil) == .unmeasured)
    }

    @Test func theVolumeIsFoundByUUIDWhereverItIsMounted() {
        let remounted = volume("/Volumes/Work 1")
        #expect(DeveloperStorageVolumes.mountPath(ofUUID: volumeUUID, in: [volume("/Volumes/Other", uuid: "X"), remounted]) == "/Volumes/Work 1")
        #expect(DeveloperStorageVolumes.mountPath(ofUUID: volumeUUID, in: [volume("/Volumes/Work", uuid: "X")]) == nil,
                "a different drive with the same name is not the chosen one")
    }
}

@Suite struct DeveloperStorageMovePlanTests {
    /// Tools left out of `sizes` count as measured and empty, so tests that are not about sizes need not list them.
    private func input(_ selection: [DeveloperStorageTool: DeveloperStorageMoveItem.Mode?], sizes: [DeveloperStorageTool: DeveloperStorageSize] = [:],
                       current: [DeveloperStorageTool: String] = [:], volume target: SystemDataExternalVolumes.Volume = volume(),
                       speed: DeveloperStorageVolumes.Speed = .fast, running: Set<String> = [], record: DeveloperStorageRecord? = nil,
                       otherBuild: Bool = false) -> DeveloperStoragePlanner.MoveInput {
        let measured = selection.keys.reduce(into: sizes) { result, tool in if result[tool] == nil { result[tool] = .known(0) } }
        return .init(selection: selection, sizes: measured, context: DeveloperStorageContext(home: home, currentValues: current), volume: target,
              speed: speed, runningProcesses: running, record: record, otherBuildManages: otherBuild)
    }

    @Test func rebuildableCachesSwitchAndEverythingElseCopies() throws {
        let plan = try DeveloperStoragePlanner.planMove(input([.xcodeDerivedData: nil, .xcodeArchives: nil, .ollamaModels: .switchOnly],
                                                              sizes: [.xcodeDerivedData: .known(30), .xcodeArchives: .known(10),
                                                                      .ollamaModels: .known(5)]))
        let modes = Dictionary(uniqueKeysWithValues: plan.items.map { ($0.tool, $0.mode) })
        #expect(modes == [.xcodeDerivedData: .switchOnly, .xcodeArchives: .copy, .ollamaModels: .copy],
                "models cannot be switched without copying, even when asked")
        #expect(plan.bytesToCopy == 15, "switched caches are not copied")
        let archives = try #require(plan.items.first { $0.tool == .xcodeArchives })
        #expect(archives.source == "/Users/person/Library/Developer/Xcode/Archives")
        #expect(archives.destination == "/Volumes/Work/MacPocket Developer/Xcode Archives")
        #expect(archives.originalValue == nil, "an unset setting is recorded as unset")
        #expect(plan.xcodeBytes == 40, "the confirmation names what stays on the Mac for Xcode")
        let withoutXcode = try DeveloperStoragePlanner.planMove(input([.ollamaModels: nil], sizes: [.ollamaModels: .known(5)]))
        #expect(withoutXcode.xcodeBytes == nil)
    }

    @Test func aCustomLocationIsRecordedForUndo() throws {
        let plan = try DeveloperStoragePlanner.planMove(input([.xcodeArchives: nil], current: [.xcodeArchives: "/Users/person/Archives"]))
        #expect(plan.items.first?.originalValue == "/Users/person/Archives")
        #expect(plan.items.first?.source == "/Users/person/Archives")
    }

    @Test func refusesWhatCannotOrNeedNotMove() throws {
        let plan = try DeveloperStoragePlanner.planMove(input(
            [.docker: nil, .xcodeDerivedData: nil, .xcodeCompilationCache: nil, .goBuildCache: nil, .npmCache: nil, .homebrewCache: nil],
            current: [.npmCache: "/Volumes/Work/npm"], running: ["go", "Finder"],
            record: record(entry(.homebrewCache))))
        #expect(plan.items.map(\.tool) == [.xcodeDerivedData])
        #expect(plan.skipped[.docker] == .guided)
        #expect(plan.skipped[.xcodeCompilationCache] == .travelsWith(.xcodeDerivedData))
        #expect(plan.skipped[.goBuildCache] == .ownerRunning(["go"]))
        #expect(plan.skipped[.npmCache] == .alreadyOnVolume)
        #expect(plan.skipped[.homebrewCache] == .alreadyMoved)
    }

    @Test func aVariableSetInTheShellFilesIsNotMoved() {
        let context = DeveloperStorageContext(home: home, shellVariables: ["HF_HUB_CACHE": "~/.zshrc"])
        let input = DeveloperStoragePlanner.MoveInput(selection: [.huggingFaceHub: nil, .xcodeArchives: nil], sizes: [:], context: context,
                                                      volume: volume())
        #expect(DeveloperStoragePlanner.skipReason(for: .huggingFaceHub, in: input) == .setInShellFile("~/.zshrc"))
        #expect(DeveloperStoragePlanner.skipReason(for: .xcodeArchives, in: input) == nil)
    }

    /// A drive folder left by an undo or an earlier failed move: copied data would not fit into it, so the tool is
    /// not offered and the page says where the folder is. A rebuildable cache simply starts using it again.
    @Test func aFolderLeftOnTheDriveIsSaidBeforeTheMove() {
        var input = DeveloperStoragePlanner.MoveInput(selection: [.xcodeArchives: nil, .xcodeDerivedData: nil], sizes: [:],
                                                      context: DeveloperStorageContext(home: home), volume: volume())
        input.occupiedDestinations = [.xcodeArchives, .xcodeDerivedData]
        let path = DeveloperStorageVolumes.destination(for: .xcodeArchives, mountPath: volume().url.path)
        #expect(DeveloperStoragePlanner.skipReason(for: .xcodeArchives, in: input) == .driveFolderExists(path))
        #expect(DeveloperStoragePlanner.skipReason(for: .xcodeDerivedData, in: input) == nil)
        #expect(DeveloperStorageSkipReason.driveFolderExists(path).explanation.contains(path))
    }

    @Test func onlyAFolderWithSomethingInItOccupiesTheDestination() throws {
        let mount = FileManager.default.temporaryDirectory.appending(path: "occupied-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: mount) }
        let archives = DeveloperStorageVolumes.destination(for: .xcodeArchives, mountPath: mount)
        let models = DeveloperStorageVolumes.destination(for: .ollamaModels, mountPath: mount)
        try FileManager.default.createDirectory(atPath: archives, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: URL(fileURLWithPath: archives + "/a.xcarchive"))
        try FileManager.default.createDirectory(atPath: models, withIntermediateDirectories: true)
        try Data().write(to: URL(fileURLWithPath: models + "/.DS_Store"))
        #expect(DeveloperStorageVolumes.occupiedDestinations(mountPath: mount, tools: [.xcodeArchives, .ollamaModels, .npmCache]) == [.xcodeArchives])
    }

    @Test func xcodeRunningBlocksItsData() throws {
        #expect(throws: DeveloperStorageMoveProblem.nothingToMove) {
            try DeveloperStoragePlanner.planMove(input([.xcodeArchives: nil], running: ["Xcode"]))
        }
    }

    @Test func needsTwiceTheCopiedBytesFree() {
        #expect(throws: DeveloperStorageMoveProblem.notEnoughSpace(needed: 200, available: 150)) {
            try DeveloperStoragePlanner.planMove(input([.xcodeArchives: nil], sizes: [.xcodeArchives: .known(100)], volume: volume(available: 150)))
        }
        #expect(throws: Never.self) {
            try DeveloperStoragePlanner.planMove(input([.xcodeDerivedData: nil], sizes: [.xcodeDerivedData: .known(100)],
                                                  volume: volume(available: 150)))
        }
    }

    @Test func aSizeThatIsNotKnownBlocksTheMoveInsteadOfCountingAsZero() {
        let roomy = volume(available: 1_000_000)
        for size in [DeveloperStorageSize.unknown, .partial(10)] {
            #expect(throws: DeveloperStorageMoveProblem.sizeUnknown([.xcodeArchives]), "\(size)") {
                try DeveloperStoragePlanner.planMove(input([.xcodeArchives: nil, .npmCache: nil], sizes: [.xcodeArchives: size], volume: roomy))
            }
        }
        #expect(throws: DeveloperStorageMoveProblem.sizeUnknown([.xcodeDerivedData]), "a switched cache's size is shown before the move too") {
            try DeveloperStoragePlanner.planMove(input([.xcodeDerivedData: nil], sizes: [.xcodeDerivedData: .partial(10)], volume: roomy))
        }
        let missing = DeveloperStoragePlanner.MoveInput(selection: [.xcodeArchives: nil], sizes: [:],
                                                        context: DeveloperStorageContext(home: home), volume: roomy)
        #expect(throws: DeveloperStorageMoveProblem.sizeUnknown([.xcodeArchives]), "a tool without a measurement is unknown") {
            try DeveloperStoragePlanner.planMove(missing)
        }
        #expect(throws: DeveloperStorageMoveProblem.nothingToMove, "a skipped tool's size does not matter") {
            try DeveloperStoragePlanner.planMove(input([.xcodeArchives: nil], sizes: [.xcodeArchives: .unknown], running: ["Xcode"]))
        }
    }

    @Test func onlyAFinishedMeasurementIsAKnownSize() {
        var finished = StorageMeasurement()
        finished.allocatedBytes = 4_096
        #expect(DeveloperStorageMeasurements.size(from: finished) == .known(4_096))
        var cutOff = finished
        cutOff.complete = false
        cutOff.truncated = true
        #expect(DeveloperStorageMeasurements.size(from: cutOff) == .partial(4_096), "a walk that ran out of time is a lower bound")
        var unreadable = finished
        unreadable.complete = false
        unreadable.inaccessibleCount = 1
        #expect(DeveloperStorageMeasurements.size(from: unreadable) == .partial(4_096))
        var nothing = StorageMeasurement()
        nothing.complete = false
        #expect(DeveloperStorageMeasurements.size(from: nothing) == .unknown)
    }

    @Test func theCopyNeedsTwiceItsBytesPlusABlockPerEntry() {
        #expect(DeveloperStorageVolumes.requiredFreeBytes(toCopy: DeveloperStorageFingerprint(files: 2, directories: 1, bytes: 1_000))
                == (1_000 + 3 * 4_096) * 2)
        #expect(DeveloperStorageVolumes.requiredFreeBytes(toCopy: DeveloperStorageFingerprint(files: 1, bytes: .max)) == .max)
    }

    @Test func oneVolumeAtATimeAndOneBuildAtATime() {
        let elsewhere = DeveloperStorageRecord(volumeUUID: "OTHER", volumeName: "Old Drive", entries: [entry(.homebrewCache)])
        #expect(throws: DeveloperStorageMoveProblem.otherVolumeInUse("Old Drive")) {
            try DeveloperStoragePlanner.planMove(input([.xcodeArchives: nil], record: elsewhere))
        }
        #expect(throws: DeveloperStorageMoveProblem.otherBuildManages) {
            try DeveloperStoragePlanner.planMove(input([.xcodeArchives: nil], otherBuild: true))
        }
        #expect(throws: DeveloperStorageMoveProblem.volume(.fileSystem("exfat"))) {
            try DeveloperStoragePlanner.planMove(input([.xcodeArchives: nil], volume: volume(fileSystem: "exfat")))
        }
    }

    @Test func warnsAboutBuildDataOnASlowDrive() throws {
        let plan = try DeveloperStoragePlanner.planMove(input([.xcodeDerivedData: nil, .xcodeArchives: nil], speed: .slow))
        #expect(plan.slowDriveWarnings == [.xcodeDerivedData])
    }
}

@Suite struct DeveloperStorageReconcileTests {
    private let applied = mountPath + "/MacPocket Developer/Xcode Archives"

    private func steps(_ entries: DeveloperStorageEntry..., mount: String? = mountPath, current: [DeveloperStorageTool: String] = [:],
                       running: Set<String> = []) -> [DeveloperStorageStep] {
        DeveloperStoragePlanner.reconcile(DeveloperStorageRecord(volumeUUID: volumeUUID, volumeName: "Work", entries: entries),
                                          mountPath: mount, currentValues: current, runningProcesses: running)
    }

    @Test func nothingToDoWhileEverythingPointsAtTheVolume() {
        #expect(steps(entry(.xcodeArchives), current: [.xcodeArchives: applied]).isEmpty)
        #expect(steps(entry(.xcodeArchives), current: [.xcodeArchives: applied + "/"]).isEmpty, "a trailing slash is the same place")
    }

    @Test func unpluggingRestoresTheOldValueExactly() {
        #expect(steps(entry(.xcodeArchives), mount: nil, current: [.xcodeArchives: applied])
                == [.write(.xcodeArchives, value: nil, then: .fallback)], "an unset key is removed, not set to an empty string")
        #expect(steps(entry(.npmCache, original: "/Users/person/.npm-custom"), mount: nil,
                      current: [.npmCache: mountPath + "/MacPocket Developer/npm"])
                == [.write(.npmCache, value: "/Users/person/.npm-custom", then: .fallback)])
    }

    @Test func pluggingBackInReappliesAtTheNewMountPath() {
        let fallback = entry(.xcodeArchives, phase: .fallback)
        #expect(steps(fallback, mount: "/Volumes/Work 1")
                == [.write(.xcodeArchives, value: "/Volumes/Work 1/MacPocket Developer/Xcode Archives", then: .active)])
    }

    @Test func xcodePreferencesWaitUntilXcodeQuits() {
        #expect(steps(entry(.xcodeArchives), mount: nil, current: [.xcodeArchives: applied], running: ["Xcode"])
                == [.wait(.xcodeArchives, for: ["Xcode"])])
        #expect(steps(entry(.goBuildCache), mount: nil, current: [.goBuildCache: mountPath + "/MacPocket Developer/Go Build Cache"],
                      running: ["go"]) == [.write(.goBuildCache, value: nil, then: .fallback)],
                "Go's environment file can be written while go runs")
    }

    @Test func aSettingChangedOutsideMacPocketIsLeftAlone() {
        #expect(steps(entry(.xcodeArchives), mount: nil, current: [.xcodeArchives: "/Users/person/Elsewhere"])
                == [.mark(.xcodeArchives, .changedElsewhere)])
        #expect(steps(entry(.xcodeArchives, phase: .changedElsewhere), mount: nil, current: [.xcodeArchives: applied]).isEmpty)
    }

    @Test func aSettingAlreadyBackInPlaceOnlyUpdatesTheRecord() {
        #expect(steps(entry(.xcodeArchives), mount: nil) == [.mark(.xcodeArchives, .fallback)])
        #expect(steps(entry(.xcodeArchives, phase: .fallback), current: [.xcodeArchives: applied]) == [.mark(.xcodeArchives, .active)])
    }

    @Test func aMoveInterruptedBeforeSwitchingIsForgotten() {
        #expect(steps(entry(.xcodeArchives, phase: .switching)) == [.forget(.xcodeArchives)])
        #expect(steps(entry(.xcodeArchives, phase: .switching), current: [.xcodeArchives: applied]) == [.mark(.xcodeArchives, .active)])
        #expect(steps(entry(.xcodeArchives, phase: .switching), current: [.xcodeArchives: "/x"]) == [.mark(.xcodeArchives, .changedElsewhere)])
        #expect(steps(entry(.xcodeArchives, phase: .switching), mount: nil, current: [.xcodeArchives: applied]) == [.mark(.xcodeArchives, .active)],
                "a switch that landed before a crash is kept even while the drive is away")
    }

    @Test func undoRestoresEveryOldValueAndForgetsWhatIsAlreadyBack() {
        let undo = DeveloperStoragePlanner.undo(
            [entry(.xcodeArchives), entry(.npmCache, original: "/n"), entry(.homebrewCache, phase: .changedElsewhere), entry(.goBuildCache)],
            currentValues: [.xcodeArchives: applied, .npmCache: mountPath + "/MacPocket Developer/npm"], runningProcesses: [])
        #expect(undo == [.restore(.xcodeArchives, value: nil), .restore(.npmCache, value: "/n"), .forget(.homebrewCache), .forget(.goBuildCache)])
        #expect(DeveloperStoragePlanner.undo([entry(.xcodeDerivedData)], currentValues: [.xcodeDerivedData: "/v"], runningProcesses: ["Xcode"])
                == [.wait(.xcodeDerivedData, for: ["Xcode"])])
    }
}

@Suite struct DeveloperStorageRecordStoreTests {
    private func store() throws -> (DeveloperStorageRecordStore, URL) {
        let root = FileManager.default.temporaryDirectory.appending(path: "dev-storage-\(UUID().uuidString)", directoryHint: .isDirectory)
        return (DeveloperStorageRecordStore(url: root.appending(path: "nested/developer-storage.json")), root)
    }

    @Test func roundTripsAndKeepsAnAbsentOldValueAbsent() throws {
        let (store, root) = try store()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(try store.load() == nil)
        let saved = record(entry(.xcodeArchives), entry(.npmCache, original: "/n"))
        try store.save(saved)
        let loaded = try #require(try store.load())
        #expect(loaded == saved)
        #expect(loaded.entry(for: .xcodeArchives)?.originalValue == nil)
        let text = try String(contentsOf: store.url, encoding: .utf8)
        #expect(text.contains("\"volumeUUID\""))
    }

    @Test func anEmptyRecordRemovesTheFile() throws {
        let (store, root) = try store()
        defer { try? FileManager.default.removeItem(at: root) }
        try store.save(record(entry(.xcodeArchives)))
        try store.save(record())
        #expect(!FileManager.default.fileExists(atPath: store.url.path))
        try store.save(nil)
    }

    @Test func aDamagedRecordIsAnErrorNotAnEmptyRecord() throws {
        let (store, root) = try store()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: store.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{".utf8).write(to: store.url)
        #expect(throws: DeveloperStorageRecordError.self) { try store.load() }
    }

    @Test func upsertReplacesAToolsEntry() {
        var value = record(entry(.xcodeArchives))
        value.upsert(entry(.xcodeArchives, phase: .fallback))
        value.upsert(entry(.npmCache))
        #expect(value.entries.map(\.phase) == [.fallback, .active])
        value.remove(.xcodeArchives)
        #expect(value.entries.map(\.tool) == [.npmCache])
    }
}
