import Foundation
import MacPocketCore
import MacPocketTestSupport
import XCTest
@testable import MacPocketApp

/// Disk Cleaner's row and project card while one of their folders is being shrunk, with the button that stops it.
@MainActor
final class SystemDataShrinkRenderTests: XCTestCase {
    func testRunningShrinkImages() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let base = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil).map { path in
            defer { free(path) }
            return String(cString: path)
        })
        let root = URL(fileURLWithPath: base).appending(path: "shrink-images-\(UUID().uuidString)", directoryHint: .isDirectory)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let project = root.appending(path: "Projects/WeatherStation"), build = project.appending(path: ".build")
        try FileManager.default.createDirectory(at: build, withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 200_000).write(to: build.appending(path: "main.o"))

        let page = try await page(root: root, project: project, build: build)
        let row = try XCTUnwrap(page.items.first { $0.isShrinkable })
        page.startShrinking([row])
        for _ in 0..<400 where page.shrinkingID == nil { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(page.shrinkingID, row.id, "the images show a running shrink")

        page.expandedGroups = [row.group]
        for (tab, name) in [(SystemDataViewModel.Tab.items, "shrink-row"), (.projects, "shrink-project")] {
            page.tab = tab
            try PageRenderHarness.render(SystemDataView(model: page), name: "\(name)-\(pocketLocale.language.languageCode?.identifier ?? "")", into: directory,
                                         variants: PageRenderHarness.Variant.standard.filter { $0.width <= 1_000 })
        }
        page.stopShrinking()
        for _ in 0..<400 where page.shrinkingID != nil { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertNil(page.shrinkingID)
    }

    /// The shrink tool of this page never finishes on its own; stopping the shrink ends it.
    private func page(root: URL, project: URL, build: URL) async throws -> SystemDataViewModel {
        let rows = [
            SystemDataItem(id: "xcode.derivedData.WeatherStation", group: .xcode, title: "WeatherStation", detail: "Xcode build folder", safety: .review,
                           regeneration: .rebuildsLocally, paths: [build.path], sizeBytes: 4_200_000_000, action: .removeFolder, projectPath: project.path),
        ]
        let store = SystemDataHistoryStore(url: root.appending(path: "history.json"))
        try await store.saveLastReport(SystemDataReport(scannedAt: Date(), items: rows, totalBytes: 4_200_000_000, freeBytes: 90_000_000_000,
                                                        purgeableBytes: 0, complete: true))
        var environment = SystemDataEnvironment(home: root, systemRoot: root.appending(path: "system"), temporaryDirectory: root,
                                                toolSearchPaths: [], run: { _, _ in nil }, capacity: { nil })
        environment.keptOldCopies = { [] }
        let defaults = temporaryDefaults()
        defaults.set(true, forKey: SystemDataViewModel.rememberChangesKey)
        let page = SystemDataViewModel(defaults: defaults, store: store, environment: environment,
                                       shrinker: SystemDataShrinker(run: { _, _ in
                                           try? await Task.sleep(for: .seconds(60))
                                           return (1, "stopped")
                                       }, availableBytes: { _ in 1_000_000_000_000 }, busyTools: { _ in [] },
                                       now: { Date().addingTimeInterval(7_200) }, concurrency: 1),
                                       summaryFile: nil, authenticate: { _ in .approved })
        await page.restoreLastReport()
        return page
    }
}
