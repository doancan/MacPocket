import Testing
@testable import MacPocketApp

/// Which running app a Core Audio process's sound belongs to.
struct MixerProcessOwnerTests {
    private let safari = MixerRunningApp(pid: 500, bundleID: "com.apple.Safari", name: "Safari", launchTime: 1)
    private let chrome = MixerRunningApp(pid: 600, bundleID: "com.google.Chrome", name: "Chrome", launchTime: 2)
    private var running: [MixerRunningApp] { [safari, chrome] }

    @Test func theAppItselfAndItsBundledHelpersBelongToIt() {
        #expect(MixerInventory.owner(pid: 600, bundleID: "com.google.Chrome", responsiblePID: 600, running: running)?.bundleID == chrome.bundleID)
        #expect(MixerInventory.owner(pid: 601, bundleID: "com.google.Chrome.helper", responsiblePID: nil, running: running)?.bundleID == chrome.bundleID)
    }

    /// Safari plays media from WebKit's GPU process, an XPC service outside Safari's bundle ID.
    @Test func aWebKitServiceBelongsToTheAppResponsibleForIt() {
        let owner = MixerInventory.owner(pid: 700, bundleID: "com.apple.WebKit.GPU", responsiblePID: 500, running: running)
        #expect(owner?.bundleID == safari.bundleID)
    }

    @Test func aProcessNoRunningAppIsResponsibleForStaysOut() {
        #expect(MixerInventory.owner(pid: 800, bundleID: "com.apple.WebKit.GPU", responsiblePID: 800, running: running) == nil)
        #expect(MixerInventory.owner(pid: 801, bundleID: "com.apple.assistantd", responsiblePID: nil, running: running) == nil)
    }
}
