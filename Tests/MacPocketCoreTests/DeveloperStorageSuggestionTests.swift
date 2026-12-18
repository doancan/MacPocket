import Testing
@testable import MacPocketCore

@Suite struct DeveloperStorageSuggestionTests {
    private let total: Int64 = 500_000_000_000

    @Test func aLowStartupDiskSuggestsMovingDeveloperData() {
        #expect(DeveloperStorageSuggestion.applies(startupAvailableBytes: 5_000_000_000, startupTotalBytes: total, status: .notInUse))
        #expect(DeveloperStorageSuggestion.applies(startupAvailableBytes: 5_000_000_000, startupTotalBytes: total,
                                                   status: .connected(volumeName: "Work", pending: 0)), "more tools can still move")
        #expect(!DeveloperStorageSuggestion.applies(startupAvailableBytes: 250_000_000_000, startupTotalBytes: total, status: .notInUse))
        #expect(!DeveloperStorageSuggestion.applies(startupAvailableBytes: 5_000_000_000, startupTotalBytes: total,
                                                    status: .away(volumeName: "Work", pending: 0)), "nothing can move while the drive is away")
        #expect(!DeveloperStorageSuggestion.applies(startupAvailableBytes: 0, startupTotalBytes: 0, status: .notInUse), "an unread disk says nothing")
    }

    @Test func theLargestMeasuredToolsComeFirst() {
        let sizes: [DeveloperStorageTool: Int64] = [.npmCache: 2_000, .xcodeDerivedData: 90_000, .ollamaModels: 40_000, .goBuildCache: 0, .xcodeArchives: 5_000]
        #expect(DeveloperStorageSuggestion.largest(sizes) == [.xcodeDerivedData, .ollamaModels, .xcodeArchives])
        #expect(DeveloperStorageSuggestion.largest([:]).isEmpty)
    }
}
