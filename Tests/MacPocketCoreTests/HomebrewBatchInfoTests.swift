import Foundation
import Testing
@testable import MacPocketCore

@Suite struct HomebrewBatchInfoTests {
    private func client(_ fake: FakeBrew) -> HomebrewClient {
        HomebrewClient(executable: "/opt/homebrew/bin/brew", runner: fake, gate: HomebrewOperationGate(), modificationDate: { _ in nil })
    }

    @Test func readsManyPackagesInOneProcess() async throws {
        let fake = FakeBrew()
        fake.reads = ["info --json=v2 --formula wget node": .init(output: HomebrewFixtures.text("info-formula-not-installed.json"))]
        let packages = try await client(fake).details(["wget", "node", "-rf"], kind: .formula)
        #expect(packages.map(\.name) == ["wget"])
        #expect(fake.readCalls == [["info", "--json=v2", "--formula", "wget", "node"]], "an invalid name never reaches brew")
    }

    @Test func anUnknownNameIsLeftOutAndTheRestAskedAgain() async throws {
        let fake = FakeBrew()
        fake.reads = [
            "info --json=v2 --formula gone wget": .init(status: 1, errorOutput: "Error: No available formula with the name \"gone\".\n"),
            "info --json=v2 --formula wget": .init(output: HomebrewFixtures.text("info-formula-not-installed.json")),
            "info --json=v2 --cask old": .init(status: 1, errorOutput: "Error: Cask 'old' is unavailable: No Cask with this name exists.\n"),
        ]
        #expect(try await client(fake).details(["gone", "wget"], kind: .formula).map(\.name) == ["wget"])
        #expect(try await client(fake).details(["old"], kind: .cask).isEmpty)
        #expect(try await client(fake).details([], kind: .cask).isEmpty)
    }

    @Test func everyUnknownNameIsLeftOutHoweverManyThereAre() async throws {
        let fake = FakeBrew()
        fake.reads = [
            "info --json=v2 --formula a b c wget": .init(status: 1, errorOutput: "Error: No available formula with the name \"a\".\n"),
            "info --json=v2 --formula b c wget": .init(status: 1, errorOutput: "Error: No available formula with the name \"b\".\n"),
            "info --json=v2 --formula c wget": .init(status: 1, errorOutput: "Error: No available formula with the name \"c\".\n"),
            "info --json=v2 --formula wget": .init(output: HomebrewFixtures.text("info-formula-not-installed.json")),
        ]
        #expect(try await client(fake).details(["a", "b", "c", "wget"], kind: .formula).map(\.name) == ["wget"])
    }

    @Test func anotherFailureIsReported() async {
        let fake = FakeBrew()
        fake.reads = ["info --json=v2 --formula wget": .init(status: 1, errorOutput: "Error: Failed to download the package lists\n")]
        await #expect(throws: HomebrewCommandError.failed("Error: Failed to download the package lists")) {
            try await client(fake).details(["wget"], kind: .formula)
        }
    }

    @Test func listsTheNamesBrewCanInstall() async throws {
        let fake = FakeBrew()
        fake.reads = ["formulae": .init(output: "gh\nnode\nowner/tap/tool\n"), "casks": .init(output: "zed\n")]
        #expect(try await client(fake).availableNames(.formula) == ["gh", "node", "owner/tap/tool"])
        #expect(try await client(fake).availableNames(.cask) == ["zed"])
    }
}
