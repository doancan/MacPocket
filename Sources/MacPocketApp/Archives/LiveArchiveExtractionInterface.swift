import AppKit
import MacPocketCore
import MacPocketShared
import SwiftUI

/// The progress panel, the alert and the folder question, all standard macOS ones.
@MainActor
final class LiveArchiveExtractionInterface: ArchiveExtractionInterface {
    private var panel: NSPanel?
    private let model = ArchiveProgressModel()

    nonisolated init() {}

    func showProgress(_ status: ArchiveExtractionStatus, cancel: @escaping @MainActor () -> Void) {
        model.status = status
        model.cancel = cancel
        guard panel == nil else { return }
        let panel = Self.makePanel(model)
        self.panel = panel
        panel.center()
        // Opened from Finder's menu, MacPocket is not active: the panel appears without taking the keyboard.
        panel.orderFrontRegardless()
        if NSApp.isActive { panel.makeKey() }
    }

    func hideProgress() {
        panel?.orderOut(nil)
        panel = nil
    }

    static func makePanel(_ model: ArchiveProgressModel) -> NSPanel {
        let panel = OverlayPanel(contentRect: .zero, styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = String(localized: "Arşiv Çıkarma")
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        let host = NSHostingView(rootView: ArchiveProgressView(model: model))
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        return panel
    }

    func chooseFolder(for archiveName: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.message = String(localized: "“\(archiveName)” arşivinin klasörüne yazılamıyor. Dosyaların çıkarılacağı klasörü seç.")
        panel.prompt = String(localized: "Buraya Çıkar")
        NSApp.activate(ignoringOtherApps: true)
        return panel.runModal() == .OK ? panel.url : nil
    }

    func reveal(_ items: [URL]) { NSWorkspace.shared.activateFileViewerSelecting(items) }

    func report(_ failures: [ArchiveExtractionService.Failure]) {
        NSApp.activate(ignoringOtherApps: true)
        Self.makeAlert(failures).runModal()
    }

    static func makeAlert(_ failures: [ArchiveExtractionService.Failure]) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        if failures.count == 1, let failure = failures.first {
            alert.messageText = String(localized: "“\(failure.name)” çıkarılamadı")
            alert.informativeText = failure.error.localizedDescription
        } else {
            alert.messageText = String(localized: "\(failures.count) arşiv çıkarılamadı")
            alert.informativeText = failures.prefix(listedFailures).map { "\($0.name): \($0.error.localizedDescription)" }.joined(separator: "\n\n")
        }
        alert.addButton(withTitle: String(localized: "Tamam"))
        return alert
    }

    /// More would push the alert's button off a small screen.
    private static let listedFailures = 4

    /// Opening an archive made MacPocket the active app; with no window of its own to show it steps back.
    func returnToFinder() {
        guard NSApp.isActive, !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) else { return }
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.activate()
    }
}

@MainActor @Observable
final class ArchiveProgressModel {
    var status: ArchiveExtractionStatus?
    @ObservationIgnored var cancel: @MainActor () -> Void = {}

    nonisolated init() {}
}

struct ArchiveProgressView: View {
    let model: ArchiveProgressModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("“\(model.status?.archive.lastPathComponent ?? "")” çıkarılıyor")
                .lineLimit(1).truncationMode(.middle)
            ProgressView(value: model.status?.progress?.fraction)
                .progressViewStyle(.linear)
                .accessibilityLabel("Çıkarma ilerlemesi")
            HStack {
                Text(verbatim: detail).font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                Spacer()
                Button("İptal Et", role: .cancel) { model.cancel() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private var detail: String {
        guard let status = model.status else { return "" }
        let size = status.progress.map {
            "\($0.writtenBytes.formatted(.byteCount(style: .file))) / \($0.totalBytes.formatted(.byteCount(style: .file)))"
        } ?? String(localized: "Arşiv okunuyor…")
        guard status.count > 1 else { return size }
        return String(localized: "Arşiv \(status.position) / \(status.count)") + " · " + size
    }
}
