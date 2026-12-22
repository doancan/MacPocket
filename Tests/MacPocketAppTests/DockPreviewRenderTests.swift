import AppKit
import Combine
import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

@MainActor
final class DockPreviewServiceTests: XCTestCase {
    /// close() runs on every click and scroll anywhere while previews are on. With nothing open it must not publish:
    /// each @Published assignment re-renders every observer (the settings page, an open panel).
    func testClosingWithNothingOpenPublishesNothing() {
        let service = DockPreviewService.shared
        service.close()
        var changes = 0
        let subscription = service.objectWillChange.sink { changes += 1 }
        defer { subscription.cancel() }
        service.close()
        service.dismiss()
        XCTAssertEqual(changes, 0)
    }

    /// Changing a presentation option with no panel open is stored and does not re-enter the settings observer.
    func testChangingAnOptionIsStoredOnce() {
        let service = DockPreviewService.shared
        let saved = service.settings
        let stored = UserDefaults.standard.object(forKey: DockPreviewSettings.storageKey)
        defer {
            service.settings = saved
            if let stored { UserDefaults.standard.set(stored, forKey: DockPreviewSettings.storageKey) }
            else { UserDefaults.standard.removeObject(forKey: DockPreviewSettings.storageKey) }
        }
        var changes = 0
        let subscription = service.objectWillChange.sink { changes += 1 }
        defer { subscription.cancel() }
        service.settings.previewSize = saved.previewSize == .large ? .small : .large
        XCTAssertNotEqual(service.settings.previewSize, saved.previewSize)
        XCTAssertEqual(DockPreviewSettings.load().previewSize, service.settings.previewSize)
        XCTAssertEqual(changes, 1)
    }
}

/// Writes images of the Dock preview panel (each size, key and not key, the empty states) and the settings page.
/// Opt-in (`MACPOCKET_RENDER_DIR`). Nothing is ordered onto the screen: the panel view is drawn from seeded state.
@MainActor
final class DockPreviewRenderTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1512, height: 945)

    private func fixtureRows() -> [SwitchableWindow] {
        let titles = ["Proje planı — Aralık.numbers", "Uzun belge başlığı — A document with a long title 👋", "Fatura İşlemleri",
                      "Notlar", "Toplantı özeti", "Çizim taslağı"]
        return titles.enumerated().map { index, title in
            var row = SwitchableWindow(id: "fixture-\(index)", processID: 1, application: "Finder", title: title,
                                       applicationURL: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"),
                                       minimized: index == 3, hidden: false, fullScreen: false, frontmost: index == 0, windowAccessible: true,
                                       canClose: true, canMinimize: true, canFullScreen: true, launchedAt: nil, lastFocusedAt: nil)
            row.windowID = UInt32(index + 1)
            row.zOrder = index == 3 ? nil : index
            row.canResize = true
            return row
        }
    }

    private func fixtureImage(_ hue: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: 480, height: 300), flipped: false) { rect in
            NSColor(calibratedHue: hue, saturation: 0.25, brightness: 0.95, alpha: 1).setFill()
            rect.fill()
            NSColor.black.withAlphaComponent(0.12).setFill()
            NSRect(x: 0, y: rect.height - 28, width: rect.width, height: 28).fill()
            for line in 0..<6 { NSRect(x: 24, y: 220 - CGFloat(line) * 30, width: 380 - CGFloat(line) * 30, height: 10).fill() }
            return true
        }
    }

    private func render(_ service: DockPreviewService, name: String, into directory: URL) throws {
        let frame = service.layout.frame
        let variants = [PageRenderHarness.Variant(name: "light", width: frame.width + 40, height: frame.height + 40, dark: false),
                        PageRenderHarness.Variant(name: "dark", width: frame.width + 40, height: frame.height + 40, dark: true)]
        try PageRenderHarness.render(DockPreviewPanelView(service: service, controller: nil).padding(20), name: name, into: directory, variants: variants)
    }

    func testPanelRendersEverySizeAndState() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let service = DockPreviewService.shared
        let saved = service.settings
        addTeardownBlock { @MainActor in service.close(); service.settings = saved }
        let item = DockHoverItem(applicationURL: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"), application: "Finder",
                                 processIDs: [1], iconFrame: CGRect(x: 700, y: 0, width: 56, height: 56))
        let rows = fixtureRows()
        let images = Dictionary(uniqueKeysWithValues: rows.filter { !$0.minimized }.enumerated().map { ($1.id, fixtureImage(CGFloat($0) / 6)) })
        service.settings = DockPreviewSettings()
        for size in DockPreviewSize.allCases {
            service.settings.previewSize = size
            service.diagnosticSeed(item, windows: rows, images: images, visibleFrame: screen, isKey: true)
            try render(service, name: "dock-\(size.rawValue)-key", into: directory)
        }
        service.settings.previewSize = .medium
        service.diagnosticSeed(item, windows: Array(rows.prefix(2)), images: images, visibleFrame: screen, isKey: false)
        try render(service, name: "dock-medium-hover", into: directory)
        service.diagnosticSeed(item, windows: Array(rows.prefix(2)), images: images, visibleFrame: screen, isKey: true,
                               message: WindowCatalogError.expired.localizedDescription)
        try render(service, name: "dock-medium-error", into: directory)
        service.diagnosticSeed(item, windows: [], visibleFrame: screen, isKey: false)
        try render(service, name: "dock-empty", into: directory)
        service.diagnosticSeed(item, windows: [], visibleFrame: screen, isKey: false, loading: true)
        try render(service, name: "dock-loading", into: directory)
        service.settings.showMinimized = false
        service.diagnosticSeed(item, windows: rows.filter(\.minimized), visibleFrame: screen, isKey: false)
        try render(service, name: "dock-all-minimized", into: directory)
    }

    func testSettingsPageRenders() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let service = DockPreviewService.shared
        let saved = service.settings
        addTeardownBlock { @MainActor in service.settings = saved }
        var settings = DockPreviewSettings()
        settings.enabled = true
        settings.excludedPaths = ["/System/Applications/Calculator.app"]
        service.settings = settings
        try PageRenderHarness.render(DockPreviewSettingsView(), name: "dock-settings", into: directory,
                                     variants: [.init(name: "light", width: 1_000, height: 1_700, dark: false),
                                                .init(name: "dark", width: 1_000, height: 1_700, dark: true)])
        service.settings.showMinimized = false
        service.settings.windowOrder = .creation
        try PageRenderHarness.render(DockPreviewSettingsView(), name: "dock-settings-minimized-off", into: directory,
                                     variants: [.init(name: "narrow", width: 720, height: 1_700, dark: false)])
    }
}
