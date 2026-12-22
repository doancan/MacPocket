import Foundation
import Testing
@testable import MacPocketCore

@Suite struct DeveloperStorageConfigTextTests {
    @Test func npmrcKeepsEveryOtherLineByteForByte() {
        let original = "; comment\n//registry.npmjs.org/:_authToken=secret\nsave-exact = true\n"
        let set = NpmrcText.setting("cache", to: "/Volumes/Work/npm", in: original)
        #expect(set == original + "cache=/Volumes/Work/npm\n")
        #expect(NpmrcText.value(of: "cache", in: set) == "/Volumes/Work/npm")
        #expect(NpmrcText.setting("cache", to: nil, in: set) == original, "removing what was added gives the original back")
    }

    @Test func npmrcReplacesTheLastLineAndDropsEarlierOnes() {
        let text = "cache=/a\nfoo=1\ncache = \"/b\"\n"
        #expect(NpmrcText.value(of: "cache", in: text) == "/b", "npm uses the last value; quotes are not part of it")
        #expect(NpmrcText.setting("cache", to: "/c", in: text) == "foo=1\ncache=/c\n")
        #expect(NpmrcText.setting("cache", to: nil, in: "cache=/a") == "")
        #expect(NpmrcText.value(of: "cache", in: "# cache=/x\n") == nil)
    }

    @Test func npmrcQuotesPathsThatWouldOtherwiseStartAComment() {
        let path = "/Volumes/Dev#1; \"x\"/npm"
        let text = NpmrcText.setting("cache", to: path, in: "")
        #expect(text == "cache=\"/Volumes/Dev#1; \\\"x\\\"/npm\"\n")
        #expect(NpmrcText.value(of: "cache", in: text) == path)
    }

    @Test func shellFilesThatSetAVariableAreRecognised() throws {
        let text = """
        # export HOMEBREW_CACHE=/commented
        export HF_HUB_CACHE="$HOME/hf"
        GOCACHE=/tmp/go; export GOCACHE
        launchctl setenv OLLAMA_MODELS /models
        set -gx TORCH_HOME /torch
        \(try #require(DeveloperEnvironmentText.replacingBlock(in: "", with: [(name: "GRADLE_USER_HOME", value: "/g")])))
        """
        let names = DeveloperShellFiles.assignedVariables(in: text)
        #expect(names.isSuperset(of: ["HF_HUB_CACHE", "GOCACHE", "OLLAMA_MODELS", "TORCH_HOME"]))
        #expect(!names.contains("HOMEBREW_CACHE"), "a comment sets nothing")
        #expect(!names.contains("GRADLE_USER_HOME"), "MacPocket's own block is not the person's")
        let context = DeveloperStorageContext(home: "/h", shellVariables: ["npm_config_cache": "~/.zshrc"])
        #expect(context.shellFile(overriding: .npmCache) == "~/.zshrc")
        #expect(context.shellFile(overriding: .xcodeArchives) == nil)
    }

    @Test func goEnvironmentFileValues() {
        let text = "GOPROXY=direct\nGOCACHE=/Volumes/Work Drive/go\n"
        #expect(GoEnvironmentText.value(of: "GOCACHE", in: text) == "/Volumes/Work Drive/go")
        #expect(GoEnvironmentText.value(of: "GOMODCACHE", in: text) == nil)
        #expect(GoEnvironmentText.value(of: "GO", in: text) == nil)
    }

    @Test func shellBlockRoundTripsAndLeavesTheRestOfTheFileAlone() throws {
        let original = "export PATH=\"$HOME/bin:$PATH\"\n"
        let variables = [(name: "HOMEBREW_CACHE", value: "/Volumes/Work Drive/MacPocket Developer/Homebrew"),
                         (name: "OLLAMA_MODELS", value: "/Volumes/It's/models")]
        let withBlock = try #require(DeveloperEnvironmentText.replacingBlock(in: original, with: variables))
        #expect(withBlock.hasPrefix(original))
        #expect(DeveloperEnvironmentText.variables(in: withBlock).map(\.value) == variables.map(\.value))
        let updated = try #require(DeveloperEnvironmentText.replacingBlock(in: withBlock + "alias ll='ls -l'\n", with: [variables[0]]))
        #expect(updated.contains("alias ll='ls -l'"))
        #expect(DeveloperEnvironmentText.variables(in: updated).map(\.name) == ["HOMEBREW_CACHE"])
        #expect(DeveloperEnvironmentText.replacingBlock(in: withBlock, with: []) == original, "undo leaves the file as it was")
        #expect(DeveloperEnvironmentText.replacingBlock(in: "", with: []) == "")
    }

    /// A block whose end (or begin) line the person deleted, or that appears twice, has no safe extent:
    /// rewriting it would take the person's own lines along.
    @Test func aBlockWithAMissingOrRepeatedMarkerIsNeverRewritten() throws {
        let homebrew = (name: "HOMEBREW_CACHE", value: "/Volumes/W/Homebrew")
        let block = try #require(DeveloperEnvironmentText.replacingBlock(in: "export A=1\n", with: [homebrew]))
        let mine = "alias ll='ls -l'\n"
        let withoutEnd = block.replacingOccurrences(of: DeveloperEnvironmentText.endMarker + "\n", with: "") + mine
        let withoutBegin = block.replacingOccurrences(of: DeveloperEnvironmentText.beginMarker + "\n", with: "") + mine
        let twice = block + mine + block
        for damaged in [withoutEnd, withoutBegin, twice] {
            #expect(DeveloperEnvironmentText.replacingBlock(in: damaged, with: [homebrew]) == nil)
            #expect(DeveloperEnvironmentText.replacingBlock(in: damaged, with: []) == nil)
        }
        let quoted = "# see \(DeveloperEnvironmentText.beginMarker) in the docs\n"
        let afterQuote = try #require(DeveloperEnvironmentText.replacingBlock(in: quoted, with: [homebrew]))
        #expect(DeveloperEnvironmentText.replacingBlock(in: afterQuote, with: []) == quoted, "a marker inside another line is not a marker")
    }

    @Test func aDamagedShellBlockIsReportedAndTheFileStaysByteForByte() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = EnvironmentSettingStore(shellFile: root.appending(path: ".zshenv"), loginJob: root.appending(path: "LaunchAgents/job.plist"),
                                            label: "job", run: FakeLaunchd().run)
        try await store.write("HOMEBREW_CACHE", value: "/Volumes/W/Homebrew", scope: .persistent)
        var text = try String(contentsOf: store.shellFile, encoding: .utf8)
        text = text.replacingOccurrences(of: DeveloperEnvironmentText.endMarker + "\n", with: "") + "export PATH=\"$HOME/bin:$PATH\"\n"
        try Data(text.utf8).write(to: store.shellFile)
        for value in ["/Volumes/W/Other", nil] as [String?] {
            await #expect(throws: DeveloperSettingError.managedBlockDamaged(".zshenv")) {
                try await store.write("TORCH_HOME", value: value, scope: .persistent)
            }
            #expect(try String(contentsOf: store.shellFile, encoding: .utf8) == text)
        }
        #expect(throws: DeveloperSettingError.managedBlockDamaged(".zshenv")) { try store.readPersisted("HOMEBREW_CACHE") }
    }

    @Test func invalidNamesAreNeverWritten() throws {
        #expect(DeveloperEnvironmentText.isValidName("HF_HUB_CACHE"))
        #expect(!DeveloperEnvironmentText.isValidName("PATH; rm"))
        #expect(!DeveloperEnvironmentText.isValidName("1ABC"))
        let text = try #require(DeveloperEnvironmentText.replacingBlock(in: "", with: [(name: "BAD NAME", value: "/x")]))
        #expect(DeveloperEnvironmentText.variables(in: text).isEmpty)
    }

    /// The block exports a variable only while its folder exists, so shells fall back without MacPocket.
    @Test func theShellBlockFollowsTheFolder() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let present = root.appending(path: "Work Drive/it's here").path
        try FileManager.default.createDirectory(atPath: present, withIntermediateDirectories: true)
        let block = try #require(DeveloperEnvironmentText.replacingBlock(in: "", with: [(name: "MP_PRESENT", value: present),
                                                                                        (name: "MP_ABSENT", value: root.path + "/gone")]))
        let file = root.appending(path: "zshenv")
        try Data(block.utf8).write(to: file)
        let result = try await BoundedProcess.run("/bin/zsh", ["-f", "-c", "source \"$1\"; print -r -- \"${MP_PRESENT}|${MP_ABSENT-unset}\"", "zsh", file.path],
                                                  timeout: 60)
        #expect(result.output.trimmingCharacters(in: .newlines) == present + "|unset")
    }

    @Test func theLoginJobSetsOnlyExistingFolders() throws {
        let data = try DeveloperEnvironmentText.loginJob(label: "com.example.env", variables: [(name: "TORCH_HOME", value: "/Volumes/W/T")])
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(plist["Label"] as? String == "com.example.env")
        #expect(plist["RunAtLoad"] as? Bool == true)
        let arguments = try #require(plist["ProgramArguments"] as? [String])
        #expect(arguments.prefix(2) == ["/bin/sh", "-c"])
        #expect(arguments[2].contains("[ -d '/Volumes/W/T' ] && /bin/launchctl setenv TORCH_HOME '/Volumes/W/T'"))
    }
}

@Suite struct DeveloperSettingStoreTests {
    @Test func preferencesWriteReadBackAndRemoveInAThrowawayDomain() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let domain = preferencesDomain(in: root)
        let store = PreferenceSettingStore { _ in domain }
        #expect(store.read(domain: DeveloperStorageTool.xcodeDomain, key: "IDECustomDerivedDataLocation") == nil)
        store.write(domain: DeveloperStorageTool.xcodeDomain, key: "IDECustomDerivedDataLocation", value: "/Volumes/W/DD")
        #expect(store.read(domain: DeveloperStorageTool.xcodeDomain, key: "IDECustomDerivedDataLocation") == "/Volumes/W/DD")
        #expect(FileManager.default.fileExists(atPath: domain + ".plist"), "the domain's file sits in the temporary folder")
        store.write(domain: DeveloperStorageTool.xcodeDomain, key: "IDECustomDerivedDataLocation", value: nil)
        #expect(store.read(domain: DeveloperStorageTool.xcodeDomain, key: "IDECustomDerivedDataLocation") == nil)
    }

    @Test func npmrcIsEditedAtTheLinkTargetAndKeepsItsPermissions() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appending(path: "dotfiles/npmrc"), link = root.appending(path: ".npmrc")
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("//registry/:_authToken=t\n".utf8).write(to: target)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let store = NpmrcSettingStore(url: link)
        try store.write("cache", value: "/Volumes/W/npm")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == target.path, "the link stays a link")
        #expect(try store.read("cache") == "/Volumes/W/npm")
        let mode = try FileManager.default.attributesOfItem(atPath: target.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        try store.write("cache", value: nil)
        #expect(try String(contentsOf: target, encoding: .utf8) == "//registry/:_authToken=t\n")
    }

    @Test func aDotfileThatIsNotUTF8IsLeftAlone() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: ".npmrc")
        let bytes = Data([0x63, 0x61, 0x63, 0x68, 0x65, 0x3D, 0xFF, 0xFE, 0x0A])
        try bytes.write(to: file)
        #expect(throws: DeveloperSettingError.self) { try NpmrcSettingStore(url: file).write("cache", value: "/x") }
        #expect(try Data(contentsOf: file) == bytes)
    }

    @Test func environmentGoesToTheBlockTheLoginJobAndTheSession() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let launchd = FakeLaunchd()
        let store = EnvironmentSettingStore(shellFile: root.appending(path: ".zshenv"), loginJob: root.appending(path: "LaunchAgents/job.plist"),
                                            label: "job", run: launchd.run)
        try await store.write("HOMEBREW_CACHE", value: "/Volumes/W/Homebrew", scope: .persistent)
        #expect(await store.readSession("HOMEBREW_CACHE") == "/Volumes/W/Homebrew")
        #expect(try store.readPersisted("HOMEBREW_CACHE") == "/Volumes/W/Homebrew")
        #expect(FileManager.default.fileExists(atPath: store.loginJob.path))

        try await store.write("HOMEBREW_CACHE", value: nil, scope: .session)
        #expect(await store.readSession("HOMEBREW_CACHE") == nil)
        #expect(try store.readPersisted("HOMEBREW_CACHE") == "/Volumes/W/Homebrew", "following the volume leaves the file alone")

        try await store.write("HOMEBREW_CACHE", value: nil, scope: .persistent)
        #expect(!FileManager.default.fileExists(atPath: store.shellFile.path), "an empty file MacPocket made is removed")
        #expect(!FileManager.default.fileExists(atPath: store.loginJob.path))
    }

    @Test func goSettingsGoThroughGoEnv() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let go = FakeGo(file: root.appending(path: "go/env"))
        let store = GoEnvironmentSettingStore(run: go.run, executable: { "/fake/go" })
        try await store.write("GOCACHE", value: "/Volumes/W/Go Build Cache")
        #expect(try await store.read("GOCACHE") == "/Volumes/W/Go Build Cache")
        try await store.write("GOCACHE", value: nil)
        #expect(try await store.read("GOCACHE") == nil)
        #expect(go.calls.contains(["env", "-u", "GOCACHE"]))
        let missing = GoEnvironmentSettingStore(run: go.run, executable: { nil })
        await #expect(throws: DeveloperSettingError.toolMissing("go")) { try await missing.write("GOCACHE", value: "/x") }
    }
}

@Suite struct DeveloperStorageMoverTests {
    @Test func aLinkPlantedOnTheVolumeIsNotFollowed() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTree(root.appending(path: "Archives"))
        let volume = root.appending(path: "Volume")
        let elsewhere = root.appending(path: "Home")
        try FileManager.default.createDirectory(at: volume, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: volume.appending(path: "MacPocket Developer").path, withDestinationPath: elsewhere.path)
        let destination = volume.appending(path: "MacPocket Developer/Xcode Archives").path
        await #expect(throws: DeveloperStorageCopyError.unsafeDestination(volume.appending(path: "MacPocket Developer").path)) {
            try await DeveloperStorageMover().copy(from: source.path, to: destination, within: volume.path)
        }
        #expect(throws: DeveloperStorageCopyError.self) { try DeveloperStorageMover().createFolder(destination, within: volume.path) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path).isEmpty)
    }

    @Test func aSourceWithAnUnreadablePartIsNotCopied() async throws {
        let root = try temporaryRoot()
        let source = try makeTree(root.appending(path: "Models"))
        let locked = source.appending(path: "a")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
            try? FileManager.default.removeItem(at: root)
        }
        let destination = root.appending(path: "Volume/Models").path
        await #expect(throws: DeveloperStorageCopyError.unreadable(source.path)) {
            try await DeveloperStorageMover().copy(from: source.path, to: destination)
        }
        #expect(!FileManager.default.fileExists(atPath: destination))
    }

    @Test func aNamedPipeInTheSourceIsRefusedBeforeAnythingIsCopied() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTree(root.appending(path: "Models"))
        let pipe = source.appending(path: "a/b/daemon.pipe").path
        #expect(mkfifo(pipe, 0o600) == 0)
        try FileManager.default.createDirectory(at: root.appending(path: "Volume"), withIntermediateDirectories: true)
        let destination = root.appending(path: "Volume/MacPocket Developer/Models").path
        // ditto would wait for a writer until the six-hour limit; it must never be started.
        let mover = DeveloperStorageMover(run: { _, _ in Issue.record("ditto must not run"); return (1, "") })
        await #expect(throws: DeveloperStorageCopyError.specialFile(pipe)) {
            try await mover.copy(from: source.path, to: destination, within: root.appending(path: "Volume").path)
        }
        #expect(!FileManager.default.fileExists(atPath: destination))
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "Volume/MacPocket Developer").path), "no folder is created on the volume")
    }

    @Test func aFileInPlaceOfAFolderOnTheVolumeIsRefused() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let volume = root.appending(path: "Volume")
        try FileManager.default.createDirectory(at: volume, withIntermediateDirectories: true)
        let blocker = volume.appending(path: "MacPocket Developer").path
        try Data("x".utf8).write(to: URL(fileURLWithPath: blocker))
        #expect(throws: DeveloperStorageCopyError.unsafeDestination(blocker)) {
            try DeveloperStorageMover().createFolder(blocker + "/npm", within: volume.path)
        }
        #expect(throws: DeveloperStorageCopyError.notOnVolume("/elsewhere/npm")) {
            try DeveloperStorageMover().createFolder("/elsewhere/npm", within: volume.path)
        }
        try DeveloperStorageMover().createFolder(volume.appending(path: "Other/npm").path, within: volume.path)
        #expect(FileManager.default.fileExists(atPath: volume.appending(path: "Other/npm").path))
    }

    @Test func copiesVerifiesAndLeavesTheSourceAlone() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTree(root.appending(path: "Archives"))
        let destination = root.appending(path: "Volume/MacPocket Developer/Xcode Archives").path
        try await DeveloperStorageMover().copy(from: source.path, to: destination)
        #expect(DeveloperStorageMover.fingerprint(of: destination) == DeveloperStorageMover.fingerprint(of: source.path))
        #expect(FileManager.default.fileExists(atPath: source.appending(path: "a/one.txt").path))
        #expect(!FileManager.default.fileExists(atPath: destination + ".partial"))
    }

    @Test func copiesEveryNameExactlyIncludingDotUnderscoreFilesLinksAndHardLinks() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appending(path: "ms-playwright")
        let bundle = source.appending(path: "webkit-1/Filter.mlmodelc")
        try FileManager.default.createDirectory(at: bundle.appending(path: "model/weights"), withIntermediateDirectories: true)
        // Regular files whose names only look like AppleDouble companions; ditto's default mode merges them away.
        let files = ["Filter.mlmodelc/metadata.json": "{}", "Filter.mlmodelc/._metadata.json": "real data, not AppleDouble",
                     "Filter.mlmodelc/._lonely": "no companion", "Filter.mlmodelc/model/weights/._w.bin": "weights",
                     "Filter.mlmodelc/model/._weights": "beside a folder"]
        for (path, text) in files { try Data(text.utf8).write(to: source.appending(path: "webkit-1/" + path)) }
        try FileManager.default.createSymbolicLink(atPath: bundle.appending(path: "current").path, withDestinationPath: "metadata.json")
        try FileManager.default.createSymbolicLink(atPath: bundle.appending(path: "dangling").path, withDestinationPath: "/nonexistent/x")
        try FileManager.default.createSymbolicLink(atPath: source.appending(path: "home").path, withDestinationPath: root.path)
        try FileManager.default.linkItem(atPath: bundle.appending(path: "metadata.json").path, toPath: bundle.appending(path: "hard.json").path)
        let attribute = Array("kept".utf8)
        #expect(setxattr(bundle.appending(path: "metadata.json").path, "com.macpocket.test", attribute, attribute.count, 0, 0) == 0)
        let destination = root.appending(path: "Volume/MacPocket Developer/Playwright").path

        try await DeveloperStorageMover().copy(from: source.path, to: destination)

        #expect(DeveloperStorageMover.fingerprint(of: destination) == DeveloperStorageMover.fingerprint(of: source.path))
        for (path, text) in files {
            #expect(try String(contentsOfFile: destination + "/webkit-1/" + path, encoding: .utf8) == text, "\(path)")
        }
        let copiedBundle = destination + "/webkit-1/Filter.mlmodelc"
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: copiedBundle + "/current") == "metadata.json")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: copiedBundle + "/dangling") == "/nonexistent/x")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: destination + "/home") == root.path, "a link is not followed")
        var original = stat(), linked = stat()
        #expect(lstat(copiedBundle + "/metadata.json", &original) == 0 && lstat(copiedBundle + "/hard.json", &linked) == 0)
        #expect(original.st_ino == linked.st_ino, "hard links stay hard links")
        var copiedAttribute = [UInt8](repeating: 0, count: 16)
        let length = getxattr(copiedBundle + "/metadata.json", "com.macpocket.test", &copiedAttribute, copiedAttribute.count, 0, 0)
        #expect(length == attribute.count && Array(copiedAttribute.prefix(max(0, length))) == attribute, "extended attributes are kept")
    }

    @Test func aCopyThatDoesNotMatchIsDiscarded() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTree(root.appending(path: "Archives"))
        let destination = root.appending(path: "Volume/Archives").path
        let lossy = DeveloperStorageMover { _, arguments in
            try? FileManager.default.createDirectory(atPath: arguments[arguments.count - 1], withIntermediateDirectories: true)
            return (0, "")
        }
        await #expect(throws: DeveloperStorageCopyError.verificationFailed(firstDifference: "a")) {
            try await lossy.copy(from: source.path, to: destination)
        }
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "Volume").path), "the folders it created are gone")
    }

    @Test func aFailedVerificationNamesTheFirstDifferenceAndRemovesOnlyWhatItCreated() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTree(root.appending(path: "ms-playwright"))
        let volume = root.appending(path: "Volume")
        try FileManager.default.createDirectory(at: volume, withIntermediateDirectories: true)
        // Copies everything, then loses one nested file, the way ditto merged `._metadata.json` away.
        let dropsOne = DeveloperStorageMover { executable, arguments in
            let result = await DeveloperStorageMover.liveRunner(executable, arguments)
            try? FileManager.default.removeItem(atPath: arguments[arguments.count - 1] + "/a/b/two.txt")
            return result
        }
        let destination = volume.appending(path: "MacPocket Developer/Playwright").path
        await #expect(throws: DeveloperStorageCopyError.verificationFailed(firstDifference: "a/b/two.txt")) {
            try await dropsOne.copy(from: source.path, to: destination, within: volume.path)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: volume.path).isEmpty,
                "the partial copy and the MacPocket Developer folder it created are removed")
        #expect(FileManager.default.fileExists(atPath: source.appending(path: "a/b/two.txt").path))

        // A folder that was already there, with another tool's data, is left as it was.
        let other = volume.appending(path: "MacPocket Developer/npm")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        await #expect(throws: DeveloperStorageCopyError.verificationFailed(firstDifference: "a/b/two.txt")) {
            try await dropsOne.copy(from: source.path, to: destination, within: volume.path)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: volume.appending(path: "MacPocket Developer").path) == ["npm"])
    }

    @Test func aFailedCopyLeavesNothingBehindAndARepeatedOneIsAccepted() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTree(root.appending(path: "Models"))
        let destination = root.appending(path: "Volume/Models").path
        let failing = DeveloperStorageMover { _, arguments in
            try? FileManager.default.createDirectory(atPath: arguments[arguments.count - 1], withIntermediateDirectories: true)
            return (1, "disk full")
        }
        await #expect(throws: DeveloperStorageCopyError.copyFailed("disk full")) { try await failing.copy(from: source.path, to: destination) }
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "Volume").path),
                "neither the .partial folder nor the folder created for it stays")
        try await DeveloperStorageMover().copy(from: source.path, to: destination)
        try await DeveloperStorageMover().copy(from: source.path, to: destination)
        #expect(DeveloperStorageMover.fingerprint(of: destination) == DeveloperStorageMover.fingerprint(of: source.path),
                "a second attempt finds the same data in place and accepts it")
        let link = root.appending(path: "Linked")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
        await #expect(throws: DeveloperStorageCopyError.sourceIsLink(link.path)) {
            try await DeveloperStorageMover().copy(from: link.path, to: root.appending(path: "Volume/L").path)
        }
    }

    /// A copy left on the volume (say, by an undo) is taken as the finished copy only when every file holds the
    /// same bytes: counts, sizes and dates can all match data that was edited since.
    @Test func aCopyLeftOnTheVolumeIsReusedOnlyWhenItHoldsTheSameBytes() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTree(root.appending(path: "Models"))
        let destination = root.appending(path: "Volume/Models")
        try await DeveloperStorageMover().copy(from: source.path, to: destination.path)
        let edited = source.appending(path: "a/b/two.txt")
        let modified = try #require(try FileManager.default.attributesOfItem(atPath: edited.path)[.modificationDate] as? Date)
        try Data("owt".utf8).write(to: edited)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: edited.path)
        #expect(DeveloperStorageMover.fingerprint(of: destination.path) == DeveloperStorageMover.fingerprint(of: source.path))
        await #expect(throws: DeveloperStorageCopyError.destinationNotEmpty(destination.path)) {
            try await DeveloperStorageMover().copy(from: source.path, to: destination.path)
        }
        #expect(try String(contentsOf: destination.appending(path: "a/b/two.txt"), encoding: .utf8) == "two", "the copy on the volume stays")
        try FileManager.default.removeItem(at: source.appending(path: "link"))
        try FileManager.default.createSymbolicLink(atPath: source.appending(path: "link").path, withDestinationPath: "a/b/two.txt")
        try Data("two".utf8).write(to: edited)
        await #expect(throws: DeveloperStorageCopyError.destinationNotEmpty(destination.path), "a link that points elsewhere differs too") {
            try await DeveloperStorageMover().copy(from: source.path, to: destination.path)
        }
    }

    @Test func refusesAFolderThatIsNotEmptyAndStartsFreshWhenThereIsNoData() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = root.appending(path: "Volume/Models")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: destination.appending(path: "someone's.txt"))
        await #expect(throws: DeveloperStorageCopyError.destinationNotEmpty(destination.path)) {
            try await DeveloperStorageMover().copy(from: root.path, to: destination.path)
        }
        let fresh = root.appending(path: "Volume/Fresh").path
        try await DeveloperStorageMover().copy(from: root.appending(path: "missing").path, to: fresh)
        #expect(FileManager.default.fileExists(atPath: fresh))
    }
}

@Suite(.serialized) struct DeveloperStorageEngineTests {
    private struct Fixture {
        let root: URL
        let home: String
        let volume: SystemDataExternalVolumes.Volume
        let domain: String
        let engine: DeveloperStorageEngine
        let settings: DeveloperSettings
        let store: DeveloperStorageRecordStore
        let launchd: FakeLaunchd
        let go: FakeGo
        let running: RunningSet
        let history: DeveloperStorageHistoryStore
        let mounted: Flag

        func context(_ values: [DeveloperStorageTool: String] = [:]) -> DeveloperStorageContext {
            DeveloperStorageContext(home: home, currentValues: values)
        }

        func cleanUp() {
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func fixture(ditto: DeveloperStorageMover.CommandRunner? = nil, mounted: Flag = Flag(true),
                         running: RunningSet = RunningSet(), trash: FileTrashService = FileTrashService(),
                         freeSpace: @escaping DeveloperStorageEngine.FreeSpaceReader = { _ in 1_000_000_000_000 }) throws -> Fixture {
        let root = try temporaryRoot()
        let home = root.appending(path: "home").path
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        let volumeRoot = root.appending(path: "Volumes/Work Drive")
        try FileManager.default.createDirectory(at: volumeRoot, withIntermediateDirectories: true)
        let domain = preferencesDomain(in: root)
        let launchd = FakeLaunchd()
        let go = FakeGo(file: root.appending(path: "home/Library/Application Support/go/env"))
        let settings = DeveloperSettings(
            preferences: PreferenceSettingStore { _ in domain },
            goEnvironment: GoEnvironmentSettingStore(run: go.run, executable: { "/fake/go" }),
            npmrc: NpmrcSettingStore(url: URL(fileURLWithPath: home + "/.npmrc")),
            environment: EnvironmentSettingStore(shellFile: URL(fileURLWithPath: home + "/.zshenv"),
                                                 loginJob: URL(fileURLWithPath: home + "/Library/LaunchAgents/job.plist"), label: "job",
                                                 run: launchd.run))
        let store = DeveloperStorageRecordStore(url: root.appending(path: "support/developer-storage.json"))
        let volumePath = volumeRoot.path
        let history = DeveloperStorageHistoryStore(url: root.appending(path: "support/developer-storage-history.json"))
        let engine = DeveloperStorageEngine(store: store, history: history, settings: settings,
                                            mover: ditto.map { DeveloperStorageMover(run: $0) } ?? DeveloperStorageMover(), trash: trash,
                                            volumeUUID: { path in
                                                guard path == volumePath || path.hasPrefix(volumePath + "/") else { return "INTERNAL" }
                                                return mounted.value ? "VOL-UUID" : nil
                                            },
                                            runningProcesses: { running.names.intersection($0) }, freeSpace: freeSpace,
                                            makeWritable: { _, _ in (0, "") }, removalMode: { _ in .deletePermanently }, now: { Date(timeIntervalSince1970: 2_000) })
        // A volume under /Volumes is required by the rules; the fixture's lives in a temporary folder, so the
        // plan is made against a stand-in and the engine against the real folder.
        let volume = SystemDataExternalVolumes.Volume(url: volumeRoot, isLocal: true, isInternal: false, isReadOnly: false,
                                                      isRootFileSystem: false, isTimeMachineDestination: false, uuid: "VOL-UUID",
                                                      name: "Work Drive", availableBytes: 1_000_000_000_000)
        return Fixture(root: root, home: home, volume: volume, domain: domain, engine: engine, settings: settings, store: store,
                       launchd: launchd, go: go, running: running, history: history, mounted: mounted)
    }

    private func plan(_ fixture: Fixture, _ tools: [DeveloperStorageTool]) async -> DeveloperStorageMovePlan {
        let values = await fixture.settings.readAll(tools)
        let items = tools.map { tool in
            DeveloperStorageMoveItem(tool: tool, mode: DeveloperStoragePlanner.defaultMode(for: tool), source: fixture.context(values).currentLocation(of: tool),
                                     destination: DeveloperStorageVolumes.destination(for: tool, mountPath: fixture.volume.url.path), bytes: 0,
                                     originalValue: values[tool])
        }
        return DeveloperStorageMovePlan(items: items, skipped: [:], bytesToCopy: 0, slowDriveWarnings: [])
    }

    @Test func moveUnplugReplugAndUndoAll() async throws {
        let fixture = try fixture()
        defer { fixture.cleanUp() }
        let archives = try makeTree(URL(fileURLWithPath: fixture.home + "/Library/Developer/Xcode/Archives"))
        try FileManager.default.createDirectory(atPath: fixture.home, withIntermediateDirectories: true)
        try Data("registry=https://example.invalid/\ncache=/old/npm\n".utf8).write(to: URL(fileURLWithPath: fixture.home + "/.npmrc"))
        let tools: [DeveloperStorageTool] = [.xcodeArchives, .xcodeDerivedData, .npmCache, .homebrewCache, .goBuildCache]

        let failures = await fixture.engine.move(await plan(fixture, tools), to: fixture.volume).failures
        #expect(failures.isEmpty)
        let destination = { (tool: DeveloperStorageTool) in DeveloperStorageVolumes.destination(for: tool, mountPath: fixture.volume.url.path) }
        #expect(DeveloperStorageMover.fingerprint(of: destination(.xcodeArchives)) == DeveloperStorageMover.fingerprint(of: archives.path))
        #expect(FileManager.default.fileExists(atPath: destination(.xcodeDerivedData)), "a switched cache starts in an empty folder")
        var values = await fixture.settings.readAll(tools)
        for tool in tools { #expect(values[tool] == destination(tool), "\(tool)") }
        let record = try #require(try fixture.store.load())
        #expect(record.entries.allSatisfy { $0.phase == .active })
        #expect(record.entry(for: .npmCache)?.originalValue == "/old/npm")
        #expect(record.entry(for: .xcodeArchives)?.originalValue == nil)
        #expect(record.entry(for: .xcodeArchives)?.dataCopied == true)

        // Unplugged: every setting goes back to its old value, the shell block stays for the next plug-in.
        var outcome = await fixture.engine.reconcile(mounted: [])
        #expect(Set(outcome.fellBack) == Set(tools))
        values = await fixture.settings.readAll(tools)
        #expect(values[.xcodeArchives] == nil)
        #expect(values[.npmCache] == "/old/npm")
        #expect(values[.homebrewCache] == nil)
        #expect(try fixture.settings.environment.readPersisted("HOMEBREW_CACHE") == destination(.homebrewCache))
        #expect(try fixture.store.load()?.entries.allSatisfy { $0.phase == .fallback } == true)
        #expect(await fixture.engine.reconcile(mounted: []) == DeveloperStorageReconcileOutcome(), "a second pass changes nothing")

        // Plugged back in while Xcode runs: Xcode's settings wait, the others come back.
        fixture.running.names = ["Xcode"]
        outcome = await fixture.engine.reconcile(mounted: [fixture.volume])
        #expect(Set(outcome.reapplied) == [.npmCache, .homebrewCache, .goBuildCache])
        #expect(outcome.waiting[.xcodeArchives] == ["Xcode"])
        fixture.running.names = []
        outcome = await fixture.engine.reconcile(mounted: [fixture.volume])
        #expect(Set(outcome.reapplied) == [.xcodeArchives, .xcodeDerivedData])
        values = await fixture.settings.readAll(tools)
        for tool in tools { #expect(values[tool] == destination(tool), "\(tool)") }

        // Undo all: the exact old values, the data stays on the volume.
        let undoFailures = await fixture.engine.undo(tools, copyBack: false, mounted: [fixture.volume]).failures
        #expect(undoFailures.isEmpty)
        values = await fixture.settings.readAll(tools)
        #expect(values[.xcodeArchives] == nil)
        #expect(values[.npmCache] == "/old/npm")
        #expect(values[.homebrewCache] == nil)
        #expect(values[.goBuildCache] == nil)
        #expect(try String(contentsOfFile: fixture.home + "/.npmrc", encoding: .utf8) == "registry=https://example.invalid/\ncache=/old/npm\n")
        #expect(!FileManager.default.fileExists(atPath: fixture.home + "/.zshenv"))
        #expect(try fixture.store.load() == nil)
        #expect(FileManager.default.fileExists(atPath: destination(.xcodeArchives)))
    }

    @Test func undoWhileUnpluggedStillCleansTheShellBlock() async throws {
        let fixture = try fixture()
        defer { fixture.cleanUp() }
        _ = await fixture.engine.move(await plan(fixture, [.huggingFaceHub]), to: fixture.volume)
        _ = await fixture.engine.reconcile(mounted: [])
        #expect(await fixture.engine.undo([.huggingFaceHub], copyBack: false, mounted: []).failures.isEmpty)
        #expect(try fixture.settings.environment.readPersisted("HF_HUB_CACHE") == nil)
        #expect(try fixture.store.load() == nil)
    }

    @Test func aSettingChangedByThePersonIsNeverOverwritten() async throws {
        let fixture = try fixture()
        defer { fixture.cleanUp() }
        _ = await fixture.engine.move(await plan(fixture, [.xcodeDerivedData]), to: fixture.volume)
        try await fixture.settings.write(.xcodeDerivedData, value: "/Users/person/MyDerivedData", scope: .persistent)
        _ = await fixture.engine.reconcile(mounted: [])
        #expect(try await fixture.settings.read(.xcodeDerivedData) == "/Users/person/MyDerivedData")
        #expect(try fixture.store.load()?.entry(for: .xcodeDerivedData)?.phase == .changedElsewhere)
    }

    @Test func aRunningOwnerStopsTheMoveBeforeAnythingIsCopied() async throws {
        let fixture = try fixture()
        defer { fixture.cleanUp() }
        _ = try makeTree(URL(fileURLWithPath: fixture.home + "/.ollama/models"))
        fixture.running.names = ["ollama"]
        let failures = await fixture.engine.move(await plan(fixture, [.ollamaModels]), to: fixture.volume).failures
        #expect(failures[.ollamaModels] != nil)
        #expect(!FileManager.default.fileExists(atPath: DeveloperStorageVolumes.destination(for: .ollamaModels, mountPath: fixture.volume.url.path)))
        #expect(try fixture.store.load() == nil)
    }

    @Test func aFolderNotOnTheChosenVolumeIsRefused() async throws {
        let fixture = try fixture()
        defer { fixture.cleanUp() }
        let impostor = SystemDataExternalVolumes.Volume(url: fixture.root.appending(path: "Volumes/Stale"), isLocal: true, isInternal: false,
                                                        isReadOnly: false, isRootFileSystem: false, isTimeMachineDestination: false,
                                                        uuid: "VOL-UUID", name: "Work Drive")
        let failures = await fixture.engine.move(await plan(fixture, [.torchHome]), to: impostor).failures
        #expect(failures[.torchHome] != nil)
        #expect(try await fixture.settings.read(.torchHome) == nil)
    }

    @Test func deletingTheOldGradleCopyKeepsItsConfiguration() async throws {
        let fixture = try fixture()
        defer { fixture.cleanUp() }
        let gradle = URL(fileURLWithPath: fixture.home + "/.gradle")
        try FileManager.default.createDirectory(at: gradle.appending(path: "caches/modules-2"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: gradle.appending(path: "caches/modules-2/a.jar"))
        try Data("org.gradle.jvmargs=-Xmx4g\n".utf8).write(to: gradle.appending(path: "gradle.properties"))
        #expect(await fixture.engine.move(await plan(fixture, [.gradleUserHome]), to: fixture.volume).failures.isEmpty)
        try await fixture.engine.deleteOldCopy(of: .gradleUserHome, mounted: [fixture.volume])
        #expect(!FileManager.default.fileExists(atPath: gradle.appending(path: "caches").path))
        #expect(FileManager.default.fileExists(atPath: gradle.appending(path: "gradle.properties").path))
        #expect(try fixture.store.load()?.entry(for: .gradleUserHome)?.oldCopyRemoved == true)
        await #expect(throws: DeveloperStorageEngineError.oldCopyMissing) {
            try await fixture.engine.deleteOldCopy(of: .gradleUserHome, mounted: [fixture.volume])
        }
        await #expect(throws: DeveloperStorageEngineError.volumeAway, "copying back needs the drive") {
            let failures = await fixture.engine.undo([.gradleUserHome], copyBack: true, mounted: []).failures
            if failures[.gradleUserHome] != nil { throw DeveloperStorageEngineError.volumeAway }
        }
        #expect(try fixture.store.load()?.entry(for: .gradleUserHome) != nil, "a refused undo keeps the record")

        // Undo with copy back brings the data home before switching.
        #expect(await fixture.engine.undo([.gradleUserHome], copyBack: true, mounted: [fixture.volume]).failures.isEmpty)
        #expect(FileManager.default.fileExists(atPath: gradle.appending(path: "caches/modules-2/a.jar").path))
        #expect(try String(contentsOf: gradle.appending(path: "gradle.properties"), encoding: .utf8) == "org.gradle.jvmargs=-Xmx4g\n")
        #expect(try await fixture.settings.read(.gradleUserHome) == nil)
    }

    /// Copying back fills the startup disk, not the drive: its free space is checked against the drive copy before
    /// ditto writes anything there.
    @Test func undoDoesNotCopyBackMoreThanTheStartupDiskHolds() async throws {
        let homeFree: Int64 = 1_000
        let fixture = try fixture(freeSpace: { path in path.contains("/Volumes/Work Drive") ? 1_000_000_000_000 : homeFree })
        defer { fixture.cleanUp() }
        let archives = try makeTree(URL(fileURLWithPath: fixture.home + "/Library/Developer/Xcode/Archives"))
        #expect(await fixture.engine.move(await plan(fixture, [.xcodeArchives]), to: fixture.volume).failures.isEmpty)
        try await fixture.engine.deleteOldCopy(of: .xcodeArchives, mounted: [fixture.volume])
        #expect(!FileManager.default.fileExists(atPath: archives.path))
        let drive = DeveloperStorageVolumes.destination(for: .xcodeArchives, mountPath: fixture.volume.url.path)
        let needed = DeveloperStorageVolumes.requiredFreeBytes(toCopy: try #require(DeveloperStorageMover.fingerprint(of: drive)))

        let failures = await fixture.engine.undo([.xcodeArchives], copyBack: true, mounted: [fixture.volume]).failures
        #expect(failures[.xcodeArchives] == DeveloperStorageEngineError.notEnoughSpace(needed: needed, available: homeFree).localizedDescription)
        #expect(!FileManager.default.fileExists(atPath: archives.path), "nothing was copied back")
        #expect(try FileManager.default.contentsOfDirectory(atPath: archives.deletingLastPathComponent().path).allSatisfy { !$0.contains("partial") })
        #expect(try await fixture.settings.read(.xcodeArchives) == drive, "the setting stays on the drive")
        #expect(try fixture.store.load()?.entry(for: .xcodeArchives)?.oldCopyRemoved == true)
    }

    @Test func theOldCopyIsNotOfferedOnceTheToolFellBack() async throws {
        let fixture = try fixture()
        defer { fixture.cleanUp() }
        _ = try makeTree(URL(fileURLWithPath: fixture.home + "/Library/Developer/Xcode/Archives"))
        #expect(await fixture.engine.move(await plan(fixture, [.xcodeArchives]), to: fixture.volume).failures.isEmpty)
        _ = await fixture.engine.reconcile(mounted: [])
        await #expect(throws: DeveloperStorageEngineError.volumeAway, "while away the tool works in the old location") {
            try await fixture.engine.deleteOldCopy(of: .xcodeArchives, mounted: [])
        }
        _ = await fixture.engine.reconcile(mounted: [fixture.volume])
        #expect(try fixture.store.load()?.entry(for: .xcodeArchives)?.phase == .active)
        await #expect(throws: DeveloperStorageEngineError.oldCopyMayHaveNewData, "archives made meanwhile exist only there") {
            try await fixture.engine.deleteOldCopy(of: .xcodeArchives, mounted: [fixture.volume])
        }
        #expect(FileManager.default.fileExists(atPath: fixture.home + "/Library/Developer/Xcode/Archives/a/one.txt"))
    }

    @Test func aRemountAtAnotherPathUpdatesTheShellBlockToo() async throws {
        let fixture = try fixture()
        defer { fixture.cleanUp() }
        let failures = await fixture.engine.move(await plan(fixture, [.homebrewCache]), to: fixture.volume).failures
        #expect(failures.isEmpty, "\(failures)")
        _ = await fixture.engine.reconcile(mounted: [])
        let moved = fixture.root.appending(path: "Volumes/Work Drive 1")
        try FileManager.default.moveItem(at: fixture.volume.url, to: moved)
        let remounted = SystemDataExternalVolumes.Volume(url: moved, isLocal: true, isInternal: false, isReadOnly: false, isRootFileSystem: false,
                                                         isTimeMachineDestination: false, uuid: "VOL-UUID", name: "Work Drive")
        let engine = DeveloperStorageEngine(store: fixture.store, history: fixture.history, settings: fixture.settings,
                                            volumeUUID: { $0.hasPrefix(moved.path) ? "VOL-UUID" : "INTERNAL" }, runningProcesses: { _ in [] })
        let outcome = await engine.reconcile(mounted: [remounted])
        #expect(outcome.reapplied == [.homebrewCache])
        let expected = moved.path + "/MacPocket Developer/Homebrew"
        #expect(try fixture.settings.environment.readPersisted("HOMEBREW_CACHE") == expected)
        #expect(try await fixture.settings.read(.homebrewCache) == expected)
        #expect(try fixture.store.load()?.entry(for: .homebrewCache)?.appliedValue == expected)
    }

    @Test func aSettingThatCannotBeReadIsNeitherFollowedNorForgotten() async throws {
        let fixture = try fixture()
        defer { fixture.cleanUp() }
        #expect(await fixture.engine.move(await plan(fixture, [.goBuildCache]), to: fixture.volume).failures.isEmpty)
        fixture.go.failing = true
        let outcome = await fixture.engine.reconcile(mounted: [])
        #expect(outcome.failed[.goBuildCache] != nil)
        #expect(try fixture.store.load()?.entry(for: .goBuildCache)?.phase == .active)
        let undo = await fixture.engine.undo([.goBuildCache], copyBack: false, mounted: []).failures
        #expect(undo[.goBuildCache] != nil)
        #expect(try fixture.store.load()?.entry(for: .goBuildCache) != nil, "the old value is kept for a later undo")
    }

    @Test func theGoPathSavedInGosFileIsReadThroughTheEngine() async throws {
        let fixture = try fixture()
        defer { fixture.cleanUp() }
        #expect(await fixture.engine.goEnvironmentPath() == nil)
        try await fixture.settings.goEnvironment.write("GOPATH", value: "/Volumes/Work Drive/go")
        #expect(await fixture.engine.goEnvironmentPath() == "/Volumes/Work Drive/go")
        fixture.go.failing = true
        #expect(await fixture.engine.goEnvironmentPath() == nil, "a Go install that cannot answer leaves the default in place")
    }

    @Test func aCopyThatFailsMidwayChangesNoSettingAndIsReported() async throws {
        let fixture = try fixture(ditto: { _, arguments in
            try? FileManager.default.createDirectory(atPath: arguments[arguments.count - 1] + "/half", withIntermediateDirectories: true)
            return (1, "ditto: No space left on device")
        })
        defer { fixture.cleanUp() }
        _ = try makeTree(URL(fileURLWithPath: fixture.home + "/.cache/huggingface/hub"))
        let events = await fixture.engine.move(await plan(fixture, [.huggingFaceHub]), to: fixture.volume)
        #expect(events.failures[.huggingFaceHub]?.contains("No space left") == true)
        #expect(try await fixture.settings.read(.huggingFaceHub) == nil)
        #expect(try fixture.store.load() == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.volume.url.path).isEmpty,
                "the partial copy and the MacPocket Developer folder created for it are removed")
        #expect(try fixture.history.load().last?.outcome == .failed(events.failures[.huggingFaceHub] ?? ""))
    }

    /// The plan's sizes are older than the copy; the engine checks the drive again with the exact source and
    /// stops before ditto runs, so neither the source nor the drive is touched.
    @Test func tooLittleFreeSpaceStopsTheCopyBeforeAnythingIsWritten() async throws {
        let available: Int64 = 20_000
        let fixture = try fixture(ditto: { _, _ in
            Issue.record("ditto must not run")
            return (1, "")
        }, freeSpace: { _ in available })
        defer { fixture.cleanUp() }
        let source = try makeTree(URL(fileURLWithPath: fixture.home + "/Library/Developer/Xcode/Archives"))
        let before = try #require(DeveloperStorageMover.fingerprint(of: source.path))
        let events = await fixture.engine.move(await plan(fixture, [.xcodeArchives]), to: fixture.volume)
        let needed = DeveloperStorageVolumes.requiredFreeBytes(toCopy: before)
        #expect(needed > available)
        #expect(events.failures[.xcodeArchives] == DeveloperStorageEngineError.notEnoughSpace(needed: needed, available: available).localizedDescription)
        #expect(DeveloperStorageMover.fingerprint(of: source.path) == before, "the source is untouched")
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.volume.url.path).isEmpty,
                "no copy, partial copy or MacPocket Developer folder is left on the drive")
        #expect(try await fixture.settings.read(.xcodeArchives) == nil)
        #expect(try fixture.store.load() == nil)
        #expect(try fixture.history.load().last?.outcome == .failed(events.failures[.xcodeArchives] ?? ""))
    }

    @Test func freeSpaceThatCannotBeReadStopsTheCopy() async throws {
        let fixture = try fixture(ditto: { _, _ in
            Issue.record("ditto must not run")
            return (1, "")
        }, freeSpace: { _ in throw CocoaError(.fileReadNoPermission) })
        defer { fixture.cleanUp() }
        let source = try makeTree(URL(fileURLWithPath: fixture.home + "/.ollama/models"))
        let before = DeveloperStorageMover.fingerprint(of: source.path)
        let events = await fixture.engine.move(await plan(fixture, [.ollamaModels]), to: fixture.volume)
        let reason = CocoaError(.fileReadNoPermission).localizedDescription
        #expect(events.failures[.ollamaModels] == DeveloperStorageEngineError.freeSpaceUnreadable(reason).localizedDescription,
                "the message says why the free space could not be read")
        #expect(DeveloperStorageMover.fingerprint(of: source.path) == before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.volume.url.path).isEmpty)
        #expect(try await fixture.settings.read(.ollamaModels) == nil)
        #expect(try fixture.store.load() == nil)
    }

    @Test func exactlyTheRequiredFreeSpaceIsEnough() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTree(root.appending(path: "source"))
        let needed = DeveloperStorageVolumes.requiredFreeBytes(toCopy: try #require(DeveloperStorageMover.fingerprint(of: source.path)))
        #expect(throws: Never.self) { try DeveloperStorageEngine.ensureRoom(toCopy: #require(DeveloperStorageMover.fingerprint(of: source.path)),
                                                                            available: needed) }
        #expect(throws: DeveloperStorageEngineError.notEnoughSpace(needed: needed, available: needed - 1)) {
            try DeveloperStorageEngine.ensureRoom(toCopy: #require(DeveloperStorageMover.fingerprint(of: source.path)), available: needed - 1)
        }
    }

    @Test func aVolumeUnpluggedDuringTheCopyKeepsTheOldSetting() async throws {
        let mounted = Flag(true)
        let fixture = try fixture(ditto: { executable, arguments in
            let result = await DeveloperStorageMover.liveRunner(executable, arguments)
            mounted.value = false
            return result
        }, mounted: mounted)
        defer { fixture.cleanUp() }
        _ = try makeTree(URL(fileURLWithPath: fixture.home + "/Library/Developer/Xcode/Archives"))
        let events = await fixture.engine.move(await plan(fixture, [.xcodeArchives]), to: fixture.volume)
        #expect(events.failures[.xcodeArchives] != nil)
        #expect(try await fixture.settings.read(.xcodeArchives) == nil)
        #expect(try fixture.store.load() == nil)
        #expect(FileManager.default.fileExists(atPath: fixture.home + "/Library/Developer/Xcode/Archives/a/one.txt"))
    }

    @Test func aToolOpenedDuringTheCopyStopsTheSwitch() async throws {
        let running = RunningSet()
        let fixture = try fixture(ditto: { executable, arguments in
            let result = await DeveloperStorageMover.liveRunner(executable, arguments)
            running.names = ["Xcode"]
            return result
        }, running: running)
        defer { fixture.cleanUp() }
        _ = try makeTree(URL(fileURLWithPath: fixture.home + "/Library/Developer/Xcode/Archives"))
        let events = await fixture.engine.move(await plan(fixture, [.xcodeArchives]), to: fixture.volume)
        #expect(events.failures[.xcodeArchives] == DeveloperStorageEngineError.ownerRunning(["Xcode"]).localizedDescription)
        #expect(try await fixture.settings.read(.xcodeArchives) == nil)
        #expect(try fixture.store.load() == nil)
    }

    /// Stopping kills ditto: the partial copy goes, no setting changes, and the tools not reached yet are skipped.
    @Test func aStoppedMoveLeavesBothSidesAsTheyWere() async throws {
        let started = Flag(false)
        let fixture = try fixture(ditto: { _, _ in
            started.value = true
            // ditto runs until the move is stopped; BoundedProcess reports the stop as a failure.
            try? await Task.sleep(for: .seconds(60))
            return (1, "İşlem durduruldu.")
        })
        defer { fixture.cleanUp() }
        let archives = try makeTree(URL(fileURLWithPath: fixture.home + "/Library/Developer/Xcode/Archives"))
        _ = try makeTree(URL(fileURLWithPath: fixture.home + "/.ollama/models"))
        let before = DeveloperStorageMover.fingerprint(of: archives.path)
        let plan = await plan(fixture, [.xcodeArchives, .ollamaModels])
        let move = Task { await fixture.engine.move(plan, to: fixture.volume) }
        while !started.value { try await Task.sleep(for: .milliseconds(10)) }
        move.cancel()
        let events = await move.value

        let stopped = DeveloperStorageEngineError.stopped.localizedDescription
        #expect(events.map(\.outcome) == [.skipped(stopped), .skipped(stopped)])
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.volume.url.path).isEmpty, "no partial copy is left on the drive")
        #expect(DeveloperStorageMover.fingerprint(of: archives.path) == before)
        #expect(try await fixture.settings.read(.xcodeArchives) == nil)
        #expect(try await fixture.settings.read(.ollamaModels) == nil)
        #expect(try fixture.store.load() == nil)
    }

    /// A stop that arrives once the copy is verified, before the switch, removes that copy: a copy without a record
    /// would only block the next move.
    @Test func aMoveStoppedAfterTheCopyRemovesTheCopy() async throws {
        let box = TaskBox()
        let fixture = try fixture(ditto: { executable, arguments in
            let result = await DeveloperStorageMover.liveRunner(executable, arguments)
            await box.cancel()
            return result
        })
        defer { fixture.cleanUp() }
        _ = try makeTree(URL(fileURLWithPath: fixture.home + "/Library/Developer/Xcode/Archives"))
        let plan = await plan(fixture, [.xcodeArchives])
        let move = Task { await fixture.engine.move(plan, to: fixture.volume) }
        box.set(move)
        let events = await move.value
        #expect(events.map(\.outcome) == [.skipped(DeveloperStorageEngineError.stopped.localizedDescription)])
        #expect(!FileManager.default.fileExists(atPath: DeveloperStorageVolumes.destination(for: .xcodeArchives, mountPath: fixture.volume.url.path)))
        #expect(try await fixture.settings.read(.xcodeArchives) == nil)
        #expect(try fixture.store.load() == nil)
    }

    /// An empty folder already waiting at the destination is reused by the copy; a stop afterwards removes the copy and
    /// leaves the empty folder as it was.
    @Test func aMoveStoppedAfterTheCopyKeepsAnEmptyDestinationFolder() async throws {
        let box = TaskBox()
        let fixture = try fixture(ditto: { executable, arguments in
            let result = await DeveloperStorageMover.liveRunner(executable, arguments)
            await box.cancel()
            return result
        })
        defer { fixture.cleanUp() }
        _ = try makeTree(URL(fileURLWithPath: fixture.home + "/Library/Developer/Xcode/Archives"))
        let destination = DeveloperStorageVolumes.destination(for: .xcodeArchives, mountPath: fixture.volume.url.path)
        try FileManager.default.createDirectory(atPath: destination, withIntermediateDirectories: true)
        let plan = await plan(fixture, [.xcodeArchives])
        let move = Task { await fixture.engine.move(plan, to: fixture.volume) }
        box.set(move)
        let events = await move.value
        #expect(events.map(\.outcome) == [.skipped(DeveloperStorageEngineError.stopped.localizedDescription)])
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination).isEmpty)
        #expect(try fixture.store.load() == nil)
    }

    @Test func aSettingThatDoesNotReadBackIsRolledBack() async throws {
        let fixture = try fixture()
        defer { fixture.cleanUp() }
        fixture.go.ignoresWrites = true
        let events = await fixture.engine.move(await plan(fixture, [.goModuleCache]), to: fixture.volume)
        #expect(events.failures[.goModuleCache] != nil)
        #expect(try fixture.store.load() == nil, "no entry stays for a switch that did not happen")
        #expect(try await fixture.settings.read(.goModuleCache) == nil)
    }

    @Test func everySelectedToolGetsAResult() async throws {
        let fixture = try fixture()
        defer { fixture.cleanUp() }
        let base = await plan(fixture, [.npmCache])
        let withSkip = DeveloperStorageMovePlan(items: base.items, skipped: [.xcodeCompilationCache: .travelsWith(.xcodeDerivedData)],
                                                bytesToCopy: 0, slowDriveWarnings: [])
        let events = await fixture.engine.move(withSkip, to: fixture.volume)
        #expect(events.map(\.tool) == [.xcodeCompilationCache, .npmCache])
        #expect(events.map(\.outcome) == [.skipped(DeveloperStorageSkipReason.travelsWith(.xcodeDerivedData).explanation), .done])
        #expect(try fixture.history.load() == events)
    }

    @Test func theOldCopyIsKeptWhenItChangedAfterTheMoveOrTheSettingMovedOn() async throws {
        let fixture = try fixture()
        defer { fixture.cleanUp() }
        let archives = try makeTree(URL(fileURLWithPath: fixture.home + "/Library/Developer/Xcode/Archives"))
        #expect(await fixture.engine.move(await plan(fixture, [.xcodeArchives]), to: fixture.volume).failures.isEmpty)
        try Data("new".utf8).write(to: archives.appending(path: "added.xcarchive"))
        await #expect(throws: DeveloperStorageEngineError.oldCopyUnverified) {
            try await fixture.engine.deleteOldCopy(of: .xcodeArchives, mounted: [fixture.volume])
        }
        try FileManager.default.removeItem(at: archives.appending(path: "added.xcarchive"))
        try await fixture.settings.write(.xcodeArchives, value: "/Users/person/Elsewhere", scope: .persistent)
        await #expect(throws: DeveloperStorageEngineError.settingChanged) {
            try await fixture.engine.deleteOldCopy(of: .xcodeArchives, mounted: [fixture.volume])
        }
        #expect(FileManager.default.fileExists(atPath: archives.appending(path: "a/one.txt").path))
        #expect(try fixture.history.load().last?.action == .removeOldCopy)
    }

    @Test func everyToolSaysWhatDeletingItsOldCopyCosts() {
        for tool in DeveloperStorageTool.allCases where tool != .docker {
            #expect(tool.oldCopyLossWarning(size: "12 GB").contains("12 GB"), "\(tool)")
        }
    }

    /// Move, undo (the copy stays on the drive), edit the data in place, move again: the drive's older copy must
    /// not become the tool's data, or deleting the old copy afterwards would throw the newer one away.
    @Test func aStaleCopyLeftOnTheDriveByAnUndoIsNeverUsed() async throws {
        let fixture = try fixture()
        defer { fixture.cleanUp() }
        let archives = try makeTree(URL(fileURLWithPath: fixture.home + "/Library/Developer/Xcode/Archives"))
        let drive = DeveloperStorageVolumes.destination(for: .xcodeArchives, mountPath: fixture.volume.url.path)
        #expect(await fixture.engine.move(await plan(fixture, [.xcodeArchives]), to: fixture.volume).failures.isEmpty)
        #expect(await fixture.engine.undo([.xcodeArchives], copyBack: false, mounted: [fixture.volume]).failures.isEmpty)
        try Data("owt".utf8).write(to: archives.appending(path: "a/b/two.txt"))

        let failures = await fixture.engine.move(await plan(fixture, [.xcodeArchives]), to: fixture.volume).failures
        #expect(failures[.xcodeArchives] == DeveloperStorageCopyError.destinationNotEmpty(drive).localizedDescription)
        #expect(try await fixture.settings.read(.xcodeArchives) == nil)
        #expect(try fixture.store.load() == nil)
        #expect(try String(contentsOfFile: drive + "/a/b/two.txt", encoding: .utf8) == "two")
        #expect(try String(contentsOf: archives.appending(path: "a/b/two.txt"), encoding: .utf8) == "owt")
    }

    /// Undo keeps the drive folder; a rebuildable cache moved again starts using it instead of refusing it.
    @Test func aCacheMovedAgainAfterUndoUsesItsDriveFolder() async throws {
        let fixture = try fixture()
        defer { fixture.cleanUp() }
        #expect(await fixture.engine.move(await plan(fixture, [.xcodeDerivedData]), to: fixture.volume).failures.isEmpty)
        let drive = DeveloperStorageVolumes.destination(for: .xcodeDerivedData, mountPath: fixture.volume.url.path)
        try Data("built".utf8).write(to: URL(fileURLWithPath: drive + "/App.build"))
        #expect(await fixture.engine.undo([.xcodeDerivedData], copyBack: false, mounted: [fixture.volume]).failures.isEmpty)

        #expect(await fixture.engine.move(await plan(fixture, [.xcodeDerivedData]), to: fixture.volume).failures.isEmpty)
        #expect(try await fixture.settings.read(.xcodeDerivedData) == drive)
        #expect(try String(contentsOfFile: drive + "/App.build", encoding: .utf8) == "built", "what the cache held stays")
    }

    /// The folder an undo left on the drive goes to the Trash, so the tool can be moved again; never while a tool
    /// uses it and never through a link.
    @Test func aFolderLeftOnTheDriveGoesToTheTrash() async throws {
        let trashed = TrashedURLs()
        let fixture = try fixture(trash: FileTrashService(move: { url in
            trashed.append(url)
            try FileManager.default.removeItem(at: url)
            return url
        }))
        defer { fixture.cleanUp() }
        _ = try makeTree(URL(fileURLWithPath: fixture.home + "/Library/Developer/Xcode/Archives"))
        let drive = DeveloperStorageVolumes.destination(for: .xcodeArchives, mountPath: fixture.volume.url.path)
        #expect(await fixture.engine.move(await plan(fixture, [.xcodeArchives]), to: fixture.volume).failures.isEmpty)
        await #expect(throws: DeveloperStorageEngineError.driveFolderInUse) {
            try await fixture.engine.trashDriveFolder(of: .xcodeArchives, on: fixture.volume)
        }
        #expect(FileManager.default.fileExists(atPath: drive))
        #expect(await fixture.engine.undo([.xcodeArchives], copyBack: false, mounted: [fixture.volume]).failures.isEmpty)

        try await fixture.engine.trashDriveFolder(of: .xcodeArchives, on: fixture.volume)
        #expect(trashed.urls.map(\.path) == [drive])
        #expect(await fixture.engine.move(await plan(fixture, [.xcodeArchives]), to: fixture.volume).failures.isEmpty)
    }

    @Test func aLinkInPlaceOfTheDriveFolderIsNotFollowedToTheTrash() async throws {
        let trashed = TrashedURLs()
        let fixture = try fixture(trash: FileTrashService(move: { url in
            trashed.append(url)
            return url
        }))
        defer { fixture.cleanUp() }
        let elsewhere = fixture.root.appending(path: "elsewhere")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let drive = DeveloperStorageVolumes.destination(for: .xcodeArchives, mountPath: fixture.volume.url.path)
        try FileManager.default.createDirectory(atPath: (drive as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: drive, withDestinationPath: elsewhere.path)
        await #expect(throws: DeveloperStorageCopyError.unsafeDestination(drive)) {
            try await fixture.engine.trashDriveFolder(of: .xcodeArchives, on: fixture.volume)
        }
        #expect(trashed.urls.isEmpty)
    }

    @Test func aDamagedShellBlockStopsTheMoveBeforeAnythingIsCopied() async throws {
        let fixture = try fixture()
        defer { fixture.cleanUp() }
        let text = DeveloperEnvironmentText.beginMarker + "\nexport PATH=\"$HOME/bin:$PATH\"\n"
        let zshenv = URL(fileURLWithPath: fixture.home + "/.zshenv")
        try Data(text.utf8).write(to: zshenv)
        let failures = await fixture.engine.move(await plan(fixture, [.homebrewCache]), to: fixture.volume).failures
        #expect(failures[.homebrewCache] == DeveloperSettingError.managedBlockDamaged(".zshenv").localizedDescription)
        #expect(try String(contentsOf: zshenv, encoding: .utf8) == text)
        #expect(!FileManager.default.fileExists(atPath: DeveloperStorageVolumes.destination(for: .homebrewCache, mountPath: fixture.volume.url.path)))
        #expect(try fixture.store.load() == nil)
    }

    @Test func copyingBackFromAMissingDriveFolderFailsAndKeepsTheSetting() async throws {
        let fixture = try fixture()
        defer { fixture.cleanUp() }
        let gradle = URL(fileURLWithPath: fixture.home + "/.gradle")
        try FileManager.default.createDirectory(at: gradle.appending(path: "caches/modules-2"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: gradle.appending(path: "caches/modules-2/a.jar"))
        #expect(await fixture.engine.move(await plan(fixture, [.gradleUserHome]), to: fixture.volume).failures.isEmpty)
        try await fixture.engine.deleteOldCopy(of: .gradleUserHome, mounted: [fixture.volume])
        let drive = DeveloperStorageVolumes.destination(for: .gradleUserHome, mountPath: fixture.volume.url.path)
        try FileManager.default.removeItem(atPath: drive)

        let failures = await fixture.engine.undo([.gradleUserHome], copyBack: true, mounted: [fixture.volume]).failures
        #expect(failures[.gradleUserHome] == DeveloperStorageEngineError.driveCopyMissing(drive).localizedDescription)
        #expect(try fixture.store.load()?.entry(for: .gradleUserHome)?.oldCopyRemoved == true, "the record still says what is missing")
        #expect(try await fixture.settings.read(.gradleUserHome) == drive)
        #expect(!FileManager.default.fileExists(atPath: gradle.appending(path: "caches").path))
    }

    @Test func aStoppedRemovalDoesNotCountAsDone() async throws {
        let fixture = try fixture()
        defer { fixture.cleanUp() }
        _ = try makeTree(URL(fileURLWithPath: fixture.home + "/Library/Developer/Xcode/Archives"))
        #expect(await fixture.engine.move(await plan(fixture, [.xcodeArchives]), to: fixture.volume).failures.isEmpty)
        let removal = Task { try await fixture.engine.deleteOldCopy(of: .xcodeArchives, mounted: [fixture.volume]) }
        removal.cancel()
        await #expect(throws: DeveloperStorageEngineError.removalStopped) { try await removal.value }
        #expect(try fixture.store.load()?.entry(for: .xcodeArchives)?.oldCopyRemoved == false)
        #expect(FileManager.default.fileExists(atPath: fixture.home + "/Library/Developer/Xcode/Archives/a/one.txt"))
    }

    @Test func withoutARecordFollowingTheVolumeReadsNothing() async throws {
        let fixture = try fixture()
        defer { fixture.cleanUp() }
        #expect(await fixture.engine.reconcile(mounted: [fixture.volume]) == DeveloperStorageReconcileOutcome())
        #expect(fixture.launchd.calls.isEmpty)
    }
}

// MARK: Helpers

private func temporaryRoot() throws -> URL {
    let base = try #require(existingCanonicalPath(FileManager.default.temporaryDirectory))
    let root = URL(fileURLWithPath: base).appending(path: "dev-storage-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
}

private func makeTree(_ folder: URL) throws -> URL {
    try FileManager.default.createDirectory(at: folder.appending(path: "a/b"), withIntermediateDirectories: true)
    try Data(String(repeating: "x", count: 10_000).utf8).write(to: folder.appending(path: "a/one.txt"))
    try Data("two".utf8).write(to: folder.appending(path: "a/b/two.txt"))
    try FileManager.default.createSymbolicLink(atPath: folder.appending(path: "link").path, withDestinationPath: "a/one.txt")
    return folder
}

/// A preferences domain stored inside `root`: an absolute-path domain keeps its plist there, so removing the
/// folder removes it, rather than leaving a file in ~/Library/Preferences.
private func preferencesDomain(in root: URL) -> String { root.appending(path: "preferences").path }

private final class RunningSet: @unchecked Sendable {
    // Only touched from the serialized test and the engine's calls into it.
    private let lock = NSLock()
    private var value: Set<String> = []
    var names: Set<String> {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

/// launchd's session environment, in memory.
private final class FakeLaunchd: @unchecked Sendable {
    // The lock guards both fields.
    private let lock = NSLock()
    private var environment: [String: String] = [:]
    private var recorded: [[String]] = []

    var calls: [[String]] { lock.withLock { recorded } }

    var run: DeveloperSettings.CommandRunner {
        { [self] _, arguments in
            lock.withLock {
                recorded.append(arguments)
                switch arguments.first {
                case "setenv": environment[arguments[1]] = arguments[2]; return (0, "")
                case "unsetenv": environment[arguments[1]] = nil; return (0, "")
                case "getenv": return (0, environment[arguments[1]] ?? "")
                default: return (1, "unexpected")
                }
            }
        }
    }
}

/// `go env` against a temporary environment file.
private final class FakeGo: @unchecked Sendable {
    // The lock guards `recorded` and `broken`; the file is only written under it.
    private let lock = NSLock()
    private let file: URL
    private var recorded: [[String]] = []
    private var broken = false
    private var ignoring = false

    init(file: URL) { self.file = file }

    /// Accepts writes without storing them, so the value read back is still the old one.
    var ignoresWrites: Bool {
        get { lock.withLock { ignoring } }
        set { lock.withLock { ignoring = newValue } }
    }

    /// Makes `go env GOENV` fail, as a broken Go install would.
    var failing: Bool {
        get { lock.withLock { broken } }
        set { lock.withLock { broken = newValue } }
    }

    var calls: [[String]] { lock.withLock { recorded } }

    var run: DeveloperSettings.CommandRunner {
        { [self] _, arguments in
            lock.withLock {
                recorded.append(arguments)
                var lines = ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
                switch Array(arguments.prefix(2)) {
                case ["env", "GOENV"]: return broken ? (1, "go: broken") : (0, file.path)
                case ["env", "-w"] where ignoring: return (0, "")
                case ["env", "-w"]:
                    let key = arguments[2].split(separator: "=", maxSplits: 1)[0]
                    lines.removeAll { $0.hasPrefix(key + "=") }
                    lines.append(arguments[2])
                case ["env", "-u"]: lines.removeAll { $0.hasPrefix(arguments[2] + "=") }
                default: return (1, "unexpected")
                }
                try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? Data((lines.joined(separator: "\n") + "\n").utf8).write(to: file)
                return (0, "")
            }
        }
    }
}

@Suite struct DeveloperStorageStatusTests {
    private func record(_ phases: [DeveloperStorageEntry.Phase]) -> DeveloperStorageRecord {
        DeveloperStorageRecord(volumeUUID: "U", volumeName: "Work", entries: phases.enumerated().map { index, phase in
            let tool = DeveloperStorageTool.allCases[index]
            return DeveloperStorageEntry(tool: tool, originalValue: nil, originalLocation: "/o", relativePath: "r", appliedValue: "/a",
                                         phase: phase, dataCopied: false, movedAt: Date(timeIntervalSince1970: 0))
        })
    }

    @Test func saysWhereBuildsGo() {
        #expect(DeveloperStorageStatus(record: nil, mountedUUIDs: [], waiting: 0) == .notInUse)
        #expect(DeveloperStorageStatus(record: record([.changedElsewhere]), mountedUUIDs: ["U"], waiting: 0) == .notInUse,
                "tools the person took back by hand are not MacPocket's any more")
        #expect(DeveloperStorageStatus(record: record([.active]), mountedUUIDs: ["U"], waiting: 0) == .connected(volumeName: "Work", pending: 0))
        let away = DeveloperStorageStatus(record: record([.fallback]), mountedUUIDs: ["OTHER"], waiting: 0)
        #expect(away == .away(volumeName: "Work", pending: 0))
        #expect(away.line?.contains("dahili") == true)
        #expect(DeveloperStorageStatus(record: record([.active]), mountedUUIDs: ["U"], waiting: 1).line != DeveloperStorageStatus.connected(volumeName: "Work", pending: 0).line)
        #expect(DeveloperStorageStatus.notInUse.line == nil)
    }

    /// A record that cannot be read is not "nothing moved": the tools may still point at the drive.
    @Test func anUnreadableRecordIsSaidAndNotTakenForNothingMoved() {
        let status = DeveloperStorageStatus(record: nil, mountedUUIDs: [], waiting: 0, recordUnreadable: true)
        #expect(status == .recordUnreadable)
        #expect(status.needsAttention)
        #expect(status.line?.contains("okunamadı") == true)
        #expect(!DeveloperStorageStatus.connected(volumeName: "Work", pending: 0).needsAttention)
        #expect(DeveloperStorageStatus.away(volumeName: "Work", pending: 0).needsAttention)
    }
}

/// The move task, cancelled from inside a fake command.
private final class TaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<[DeveloperStorageEvent], Never>?

    func set(_ task: Task<[DeveloperStorageEvent], Never>) { lock.withLock { self.task = task } }
    /// Waits until the test has handed over the task, then cancels it.
    func cancel() async {
        while lock.withLock({ task }) == nil { await Task.yield() }
        lock.withLock { task }?.cancel()
    }
}

/// What a fake Trash was handed.
private final class TrashedURLs: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [URL] = []
    var urls: [URL] { lock.withLock { stored } }
    func append(_ url: URL) { lock.withLock { stored.append(url) } }
}

/// A value tests flip from inside a fake command.
private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Bool

    init(_ value: Bool) { stored = value }

    var value: Bool {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
