import AppKit
import UniformTypeIdentifiers

/// The Finder context menu's Extract Archive, declared under `NSServices` in Info.plist.
@MainActor
final class ArchiveServiceProvider: NSObject {
    private let extract: ([URL]) -> Void

    init(extract: @escaping ([URL]) -> Void) { self.extract = extract }

    /// Registers under the port name Info.plist declares: MacPocket and MacPocket Dev each answer their own menu item.
    func register(bundle: Bundle = .main) {
        guard let services = bundle.object(forInfoDictionaryKey: "NSServices") as? [[String: Any]],
              let port = services.first?["NSPortName"] as? String else { return }
        NSRegisterServicesProvider(self, port)
    }

    /// `NSMessage` in Info.plist. Returns at once: Finder waits for the answer.
    @objc func extractArchives(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        extract(urls)
    }
}

/// Which app opens RAR archives.
@MainActor
enum RARDefaultApplication {
    /// The identifier other archive apps use too, imported in Info.plist.
    private static var type: UTType? { UTType("com.rarlab.rar-archive") }

    /// MacPocket Dev does not claim the type, so that it never competes with the installed release.
    static var isOffered: Bool { type != nil && Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") != nil }

    static var current: URL? { type.flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) } }

    static func chooseMacPocket() async throws {
        guard let type else { return }
        try await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: type)
    }
}
