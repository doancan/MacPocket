import Foundation
import MacPocketCore
import XCTest
@testable import MacPocketApp

@MainActor
final class TextSnippetServiceTests: XCTestCase {
    private var folder: URL!
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "text-snippets-\(UUID().uuidString)", directoryHint: .isDirectory)
        suiteName = "MacPocket.textSnippets.tests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func makeService() -> TextSnippetService {
        TextSnippetService(defaults: defaults, store: TextSnippetStore(url: folder.appending(path: TextSnippetStore.fileName)))
    }

    func testExpansionStartsOffAndNoTapExistsWithoutTheModule() {
        let service = makeService()
        service.loadLibraryIfNeeded()
        XCTAssertFalse(service.settings.enabled)
        XCTAssertEqual(service.status, .moduleOff)
        service.settings.enabled = true
        service.addSnippet()
        XCTAssertFalse(service.tapActive, "the module is not running")
        XCTAssertTrue(TextSnippetSettings.load(from: defaults).enabled, "the switch is stored in preferences")
    }

    func testSettingsResetElsewhereReachTheRunningService() async throws {
        let service = makeService()
        service.start()
        defer { service.stopForModule() }
        service.settings.enabled = true
        XCTAssertTrue(service.settings.enabled)
        // Settings › Reset removes the stored value without going through the service.
        defaults.removeObject(forKey: TextSnippetSettings.storageKey)
        for _ in 0..<100 where service.settings.enabled { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertFalse(service.settings.enabled, "the switch follows the stored preferences")
    }

    func testTheShortcutsSwitchKeepsPreferencesImportedWhileTheModuleIsOff() {
        let service = makeService()
        // Settings › Import writes the preferences directly while the module is off.
        var imported = TextSnippetSettings()
        imported.excludedApps = ["com.example.Terminal"]
        imported.save(to: defaults)
        service.setEnabled(true)
        let stored = TextSnippetSettings.load(from: defaults)
        XCTAssertTrue(stored.enabled)
        XCTAssertEqual(stored.excludedApps, ["com.example.Terminal"], "the switch must not write back an older copy")
    }

    func testEditsAreSavedAndLoadBack() throws {
        let service = makeService()
        service.loadLibraryIfNeeded()
        let id = try XCTUnwrap(service.addSnippet())
        var snippet = try XCTUnwrap(service.snippets.first { $0.id == id })
        XCTAssertTrue(service.issues[id]?.contains(.emptyExpansion) == true, "a new snippet needs its text")
        XCTAssertTrue(service.expandable.isEmpty)
        snippet.trigger = ";adr"
        snippet.expansion = "Çiçek Sk. 5, İstanbul"
        service.update(snippet)
        XCTAssertEqual(service.expandable.map(\.id), [id])
        service.stopForModule() // flushes the pending save
        let reloaded = makeService()
        reloaded.loadLibraryIfNeeded()
        XCTAssertEqual(reloaded.snippets, [snippet])
    }

    func testDeleteCanBeUndone() throws {
        let service = makeService()
        service.loadLibraryIfNeeded()
        let first = try XCTUnwrap(service.addSnippet())
        let second = try XCTUnwrap(service.addSnippet())
        let removed = service.snippets.enumerated().filter { $0.element.id == first }.map { (index: $0.offset, snippet: $0.element) }
        service.delete([first])
        XCTAssertEqual(service.snippets.map(\.id), [second])
        service.restore(removed)
        XCTAssertEqual(service.snippets.map(\.id), [first, second])
    }

    func testUndoStopsAtTheLibraryLimit() throws {
        let full = (0..<TextSnippetValidation.maximumSnippetCount).map { TextSnippet(trigger: ";t\($0)", expansion: "x") }
        try TextSnippetStore(url: folder.appending(path: TextSnippetStore.fileName)).save(full)
        let service = makeService()
        service.loadLibraryIfNeeded()
        let deleted = try XCTUnwrap(service.snippets.first)
        service.delete([deleted.id])
        XCTAssertNotNil(service.addSnippet(), "the freed place is taken again")
        service.restore([(index: 0, snippet: deleted)])
        XCTAssertEqual(service.snippets.count, TextSnippetValidation.maximumSnippetCount)
        XCTAssertFalse(service.snippets.contains { $0.id == deleted.id })
        service.stopForModule()
        XCTAssertEqual(try TextSnippetStore(url: folder.appending(path: TextSnippetStore.fileName)).load().count,
                       TextSnippetValidation.maximumSnippetCount, "the saved file loads back")
    }

    func testNewSnippetsGetFreeTriggers() {
        let service = makeService()
        service.loadLibraryIfNeeded()
        service.addSnippet()
        service.addSnippet()
        XCTAssertEqual(Set(service.snippets.map(\.trigger)).count, 2)
    }

    func testAnUnreadableFileIsSetAsideAndReported() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{broken".utf8).write(to: folder.appending(path: TextSnippetStore.fileName))
        let service = makeService()
        service.loadLibraryIfNeeded()
        XCTAssertTrue(service.snippets.isEmpty)
        XCTAssertNotNil(service.readProblem)
        let kept = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("text-snippets.unreadable-") }
        XCTAssertEqual(kept.count, 1, "the unreadable file is kept, not overwritten")
    }

    func testAFileFromANewerVersionIsLeftInPlaceAndNotOverwritten() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: TextSnippetStore.fileName)
        let newer = Data(#"{"version": 99, "snippets": []}"#.utf8)
        try newer.write(to: url)
        let service = makeService()
        service.loadLibraryIfNeeded()
        XCTAssertTrue(service.libraryLocked)
        XCTAssertNil(service.addSnippet())
        service.stopForModule()
        XCTAssertEqual(try Data(contentsOf: url), newer)
    }

    func testImportAddsOnlyNewTriggers() throws {
        let service = makeService()
        service.loadLibraryIfNeeded()
        let id = try XCTUnwrap(service.addSnippet())
        let trigger = try XCTUnwrap(service.snippets.first { $0.id == id }?.trigger)
        let data = try TextSnippetStore.encode([TextSnippet(trigger: trigger, expansion: "x"), TextSnippet(trigger: ";tel", expansion: "0212")])
        let result = try service.importData(data)
        XCTAssertEqual(result.added, 1)
        XCTAssertEqual(result.existing, 1)
        XCTAssertEqual(service.snippets.count, 2)
    }

    /// Opt-in images of the page with a filled library, light and dark (`MACPOCKET_RENDER_DIR`).
    func testPageRendersWithSnippets() throws {
        let directory = try PageRenderHarness.outputDirectory()
        PageRenderHarness.withPlainChrome(self)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let selected = TextSnippet(trigger: ";imza", expansion: "Saygılarımla,\n{cursor}\nAyşe Yılmaz · {date}", title: "E-posta imzası",
                                   useCount: 12, lastUsed: Date().addingTimeInterval(-3_600))
        try TextSnippetStore(url: folder.appending(path: TextSnippetStore.fileName)).save([
            selected,
            TextSnippet(trigger: ";adr", expansion: "Çiçek Sk. 5, İstanbul", title: "Ev adresi", useCount: 3),
            TextSnippet(trigger: ";m", expansion: "ayse@example.com"),
            TextSnippet(trigger: ";mail", expansion: "ayse@example.com", title: "E-posta"),
            TextSnippet(trigger: "selam", expansion: "Merhaba, nasılsın?", isEnabled: false),
        ])
        let service = makeService()
        service.loadLibraryIfNeeded()
        try PageRenderHarness.render(TextSnippetsView(service: service, selection: selected.id), name: "text-snippets", into: directory,
                                     variants: [.init(name: "light", width: 1_000, height: 1_300, dark: false),
                                                .init(name: "dark", width: 1_000, height: 1_300, dark: true),
                                                .init(name: "narrow", width: 720, height: 1_300, dark: false)])
    }
}
