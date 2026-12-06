import Foundation

/// The app a startup item belongs to, for showing its name and icon instead of a launchd label.
public struct StartupOwner: Sendable, Equatable {
    public let name: String
    /// The app bundle; it may no longer exist when the app was removed and left the job behind.
    public let bundleURL: URL?

    public init(name: String, bundleURL: URL?) {
        self.name = name
        self.bundleURL = bundleURL
    }
}

/// Finds the owning app from what the plist says, most explicit first: `AssociatedBundleIdentifiers` (what
/// Login Items uses), the app bundle that contains the program, then a label that is an installed app's ID or
/// one of its helpers (`com.vendor.app.helper`). Sharing only the vendor prefix is not ownership.
public struct StartupOwnerResolver: Sendable {
    private let applicationsByID: [String: InstalledApplication]
    private let applicationsByPath: [String: InstalledApplication]
    private let index: InstalledBundleIndex

    public init(applications: [InstalledApplication]) {
        applicationsByID = Dictionary(applications.map { ($0.bundleID.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        applicationsByPath = Dictionary(applications.map { ($0.url.standardizedFileURL.path, $0) }, uniquingKeysWith: { first, _ in first })
        index = InstalledBundleIndex(Set(applicationsByID.keys))
    }

    public func owner(label: String, associatedBundleIDs: [String], program: String?) -> StartupOwner? {
        for id in associatedBundleIDs {
            if let match = index.matchingIdentifier(id), let application = applicationsByID[match] { return Self.owner(application) }
        }
        if let program, let bundle = Self.outermostApplicationBundle(containing: program) {
            if let application = applicationsByPath[bundle.standardizedFileURL.path] { return Self.owner(application) }
            return StartupOwner(name: bundle.deletingPathExtension().lastPathComponent, bundleURL: bundle)
        }
        if let match = index.matchingIdentifier(label), let application = applicationsByID[match] { return Self.owner(application) }
        return nil
    }

    private static func owner(_ application: InstalledApplication) -> StartupOwner {
        StartupOwner(name: application.name, bundleURL: application.url)
    }

    /// `/Applications/Docker.app/Contents/Library/LoginItems/DockerHelper.app/…` → `/Applications/Docker.app`:
    /// the app the user installed, not the helper inside it.
    static func outermostApplicationBundle(containing path: String) -> URL? {
        guard path.hasPrefix("/") else { return nil }
        let components = path.split(separator: "/", omittingEmptySubsequences: true)
        guard let index = components.firstIndex(where: { $0.lowercased().hasSuffix(".app") && $0.count > 4 }) else { return nil }
        return URL(fileURLWithPath: "/" + components[...index].joined(separator: "/"), isDirectory: true)
    }
}
