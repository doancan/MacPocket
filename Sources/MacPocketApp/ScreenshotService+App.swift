import Foundation
import MacPocketScreenshot
import MacPocketShared
import MacPocketUI

extension PocketGlobalHotKey: ScreenshotHotKeyRegistering {}

extension ScreenshotHost {
    /// The app services the screenshot tool talks to: the toast, the global shortcuts and the history file.
    static var app: ScreenshotHost {
        ScreenshotHost(
            notify: { PocketToast.show($0, symbol: $1) },
            makeHotKey: { mode, action in PocketGlobalHotKey(owner: .screenshot(mode), action: action) },
            historyURL: historyURL)
    }

    private static var historyURL: URL {
        #if DEBUG
        if let url = ModuleRuntimeAudit.dataURL("screenshot-history.json") { return url }
        #endif
        let folder = PocketIdentity.supportDirectory
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("screenshot-history.json")
    }
}

extension ScreenshotService {
    /// The app's screenshot tool.
    static let shared: ScreenshotService = {
        #if DEBUG
        _ = ModuleServiceProbe("ScreenshotService")
        #endif
        return ScreenshotService(host: .app)
    }()
}
