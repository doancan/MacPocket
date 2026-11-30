import AppKit
import Quartz

/// Space-bar preview through the system's shared Quick Look panel, as Finder does it. The panel is
/// driven directly: this app has no document window that would own the preview responder chain.
@MainActor
final class QuickLookPanel: NSObject, @preconcurrency QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = QuickLookPanel()
    private var urls: [URL] = []

    var isVisible: Bool { QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible }

    /// Shows the items, or closes the panel when it is already open (Space toggles, like in Finder).
    func show(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let panel = QLPreviewPanel.shared()!
        if panel.isVisible, panel.dataSource === self, self.urls == urls {
            panel.orderOut(nil)
            return
        }
        self.urls = urls
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.currentPreviewItemIndex = 0
        panel.makeKeyAndOrderFront(nil)
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { urls.count }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        urls.indices.contains(index) ? urls[index] as NSURL : nil
    }
}
