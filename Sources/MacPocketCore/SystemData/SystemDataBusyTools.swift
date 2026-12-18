import Foundation

/// Command-line tools that write into a Safe cache while they run. An open app is seen through its bundle
/// identifier; a build or install started from a terminal, a script or an editor is not, so these rows also wait
/// until no such process is running. npm and Yarn run as `node`, a name too common on a developer's Mac to wait for,
/// so like pip and CocoaPods they are not guarded. Decided from the row's id, so a report saved before this rule is guarded
/// as well.
public enum SystemDataBusyTools {
    /// Xcode's build system and the Swift compiler write DerivedData, the compilation cache and SwiftPM's cache.
    static let swiftBuild: Set<String> = ["xcodebuild", "swift-build", "swift-frontend", "swift-package", "XCBBuildService", "SWBBuildService"]
    static let bunDeno: Set<String> = ["bun", "deno"]

    /// The process names that keep `item` from being removed while one of them runs; empty when none do.
    public static func processNames(for item: SystemDataItem) -> Set<String> {
        let id = item.id
        if id.hasPrefix(SystemDataDerivedData.legacyID) || id == "xcode.compilationCache" || id == "xcode.caches" { return swiftBuild }
        if id == "pkg.bunDeno" { return bunDeno }
        return []
    }
}
