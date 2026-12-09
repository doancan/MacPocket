import Foundation
import Testing
@testable import MacPocketCore

@Suite struct DeveloperStorageShellFilesTests {
    private let home = "/Users/dev"

    @Test func plainAssignmentsGiveTheirValuesWithHomeExpanded() {
        let text = """
        # export HF_HOME=/commented
        export HF_HOME="$HOME/models"   # where models go
        export GOPATH=${HOME}/go-work
        XDG_CACHE_HOME=~/caches
        export TORCH_HOME='/literal/$HOME'
        alias ll='ls -l'
        echo "export PLAYWRIGHT_BROWSERS_PATH=/not/an/assignment"
        """
        let values = DeveloperShellFiles.assignments(in: text, home: home).reduce(into: [String: String?]()) { $0[$1.name] = $1.value }
        #expect(values["HF_HOME"] == .some("/Users/dev/models"))
        #expect(values["GOPATH"] == .some("/Users/dev/go-work"))
        #expect(values["XDG_CACHE_HOME"] == .some("/Users/dev/caches"))
        #expect(values["TORCH_HOME"] == .some("/literal/$HOME"), "single quotes keep the text as it is")
        #expect(values["PLAYWRIGHT_BROWSERS_PATH"] == .some(nil), "text inside an echo counts as set, but with no certain value")
    }

    @Test func valuesTheShellComputesAreFoundButNotResolved() {
        let text = """
        export GOPATH=$(go env GOPATH)
        export HF_HOME=$XDG_DATA_HOME/hf
        export TORCH_HOME=relative/torch
        export GOMODCACHE=$HOMEBREW_PREFIX/mod
        [ -d /x ] && export HF_HUB_CACHE=/x
        """
        let assignments = DeveloperShellFiles.assignments(in: text, home: home)
        let names = Set(assignments.map(\.name))
        #expect(names.isSuperset(of: ["GOPATH", "HF_HOME", "TORCH_HOME", "GOMODCACHE", "HF_HUB_CACHE"]))
        #expect(assignments.allSatisfy { $0.value == nil }, "only a plain, certain value is used")
    }

    @Test func fishExportsInEverySpellingAndWindowsLineEndingsAreUnderstood() {
        let text = "set -xg GOPATH /a\nset -Ux HF_HOME /b\nset --export TORCH_HOME /c\nset -x -g XDG_CACHE_HOME /d\nset -l LOCAL_ONLY /e\n"
            + "export OLLAMA_MODELS=/models\r\n"
        let names = DeveloperShellFiles.assignedVariables(in: text)
        #expect(names.isSuperset(of: ["GOPATH", "HF_HOME", "TORCH_HOME", "XDG_CACHE_HOME", "OLLAMA_MODELS"]))
        #expect(!names.contains("LOCAL_ONLY"), "a variable that is not exported does not reach the tools")
        let values = DeveloperShellFiles.assignments(in: text, home: home)
        #expect(values.first { $0.name == "OLLAMA_MODELS" }?.value == "/models")
    }

    @Test func scanReadsEachFileThroughTheReaderAndReportsUnreadableOnes() {
        let files: [String: String] = [
            "/Users/dev/.zshrc": "export HF_HOME=$HOME/hf\nexport GOPATH=/a\n",
            "/Users/dev/.zprofile": "export GOPATH=/b\n",
        ]
        let scan = DeveloperShellFiles.scan(home: home) { url in
            if url.path == "/Users/dev/.bash_profile" { throw CocoaError(.fileReadNoPermission) }
            return files[url.path]
        }
        #expect(scan.files["HF_HOME"] == "~/.zshrc")
        #expect(scan.values["HF_HOME"] == "/Users/dev/hf")
        #expect(scan.files["GOPATH"] == "~/.zprofile", "the first file in start-up order is named")
        #expect(scan.values["GOPATH"] == nil, "two different values: which one wins depends on the shell")
        #expect(scan.unreadable == ["~/.bash_profile"])
    }

    @Test func aShellVariableThatMovesTheDefaultLocationManagesTheTool() {
        let shell = DeveloperStorageContext(home: home, shellVariables: ["HF_HOME": "~/.zshrc", "GOPATH": "~/.zprofile"],
                                            shellValues: ["HF_HOME": "/Volumes/Big/hf", "GOPATH": "/Users/dev/work"])
        #expect(shell.shellFile(overriding: .huggingFaceHub) == "~/.zshrc")
        #expect(shell.shellFile(overriding: .goModuleCache) == "~/.zprofile")
        #expect(shell.currentLocation(of: .huggingFaceHub) == "/Volumes/Big/hf/hub", "the row shows where the tool really writes")
        #expect(shell.currentLocation(of: .goModuleCache) == "/Users/dev/work/pkg/mod")
        #expect(shell.shellFile(overriding: .xcodeArchives) == nil)
        // An explicit GOMODCACHE wins over GOPATH, so GOPATH no longer decides the location.
        let explicit = DeveloperStorageContext(home: home, currentValues: [.goModuleCache: "/m"], shellVariables: ["GOPATH": "~/.zprofile"])
        #expect(explicit.shellFile(overriding: .goModuleCache) == nil)
    }

    @Test func aDirectShellValueIsTheLocationShown() {
        let context = DeveloperStorageContext(home: home, currentValues: [.huggingFaceHub: "/from/macpocket"],
                                              shellVariables: ["HF_HUB_CACHE": "~/.zshrc"], shellValues: ["HF_HUB_CACHE": "/from/shell"])
        #expect(context.currentLocation(of: .huggingFaceHub) == "/from/shell")
    }

    @Test func aManagedToolIsNotOfferedForMovingAndAnUnreadableFileBlocksToo() {
        let volume = SystemDataExternalVolumes.Volume(url: URL(fileURLWithPath: "/Volumes/Work"), isLocal: true, isInternal: false,
                                                      isReadOnly: false, isRootFileSystem: false, isTimeMachineDestination: false,
                                                      uuid: "VOL", name: "Work", availableBytes: 1 << 40)
        func reason(_ tool: DeveloperStorageTool, _ context: DeveloperStorageContext) -> DeveloperStorageSkipReason? {
            DeveloperStoragePlanner.skipReason(for: tool, in: .init(selection: [tool: nil], sizes: [:], context: context, volume: volume,
                                                                    speed: .fast, runningProcesses: [], record: nil, otherBuildManages: false))
        }
        let managed = DeveloperStorageContext(home: home, shellVariables: ["XDG_CACHE_HOME": "~/.zshrc"])
        #expect(reason(.torchHome, managed) == .setInShellFile("~/.zshrc"))
        #expect(reason(.torchHome, managed)?.explanation.hasPrefix(String(localized: "Kabuk ayarların yönetiyor")) == true)
        let unreadable = DeveloperStorageContext(home: home, unreadableShellFiles: ["~/.zprofile"])
        #expect(reason(.ollamaModels, unreadable) == .shellFileUnreadable("~/.zprofile"))
        #expect(reason(.xcodeArchives, unreadable) == nil, "Xcode's preferences do not come from shell files")
    }
}
