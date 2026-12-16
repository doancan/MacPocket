import Foundation
import Testing
@testable import MacPocketApp

@MainActor
struct MixerRunningAppsCacheTests {
    private final class Source {
        var reads = 0
        var time: TimeInterval = 100
        func read() -> [MixerRunningApp] {
            reads += 1
            return [MixerRunningApp(pid: 42, bundleID: "com.example.player\(reads)", name: "Player", launchTime: 1)]
        }
    }

    private func cache(_ source: Source) -> MixerRunningAppsCache {
        MixerRunningAppsCache(read: { source.read() }, now: { source.time })
    }

    @Test func repeatedAudioChangesReuseOneRead() {
        let source = Source()
        let cache = cache(source)
        let first = cache.current()
        source.time += 30
        let second = cache.current()
        #expect(source.reads == 1)
        #expect(second.map(\.bundleID) == first.map(\.bundleID))
    }

    @Test func anAppLaunchQuitOrActivationReadsTheListAgain() {
        let source = Source()
        let cache = cache(source)
        _ = cache.current()
        cache.invalidate()
        #expect(cache.current().first?.bundleID == "com.example.player2")
        #expect(source.reads == 2)
    }

    @Test func theListIsReadAgainAfterAMinute() {
        let source = Source()
        let cache = cache(source)
        _ = cache.current()
        source.time += MixerRunningAppsCache.maximumAge
        _ = cache.current()
        #expect(source.reads == 2)
    }

    @Test func aClockThatWentBackReadsTheListAgain() {
        let source = Source()
        let cache = cache(source)
        _ = cache.current()
        source.time -= 1
        _ = cache.current()
        #expect(source.reads == 2)
    }
}
