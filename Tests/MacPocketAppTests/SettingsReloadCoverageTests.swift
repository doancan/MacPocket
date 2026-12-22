import Foundation
import XCTest

/// Settings › Import and Reset write the stored preferences directly. A type that keeps a decoded copy of its
/// settings and saves the whole copy later writes the older values back over them unless it follows its key
/// (`DefaultsKeyObserver.follow`). There is no list of every settings key to check against: transfer takes any
/// `MacPocket.` or `switcher.` key that is not local state. So this reads the sources for every place a value is
/// saved with `save(to:)`, the form settings types use, and requires each to be followed in the same file or
/// listed below with the reason it needs no reload.
final class SettingsReloadCoverageTests: XCTestCase {
    /// "File.swift receiver" for each save site that is not followed, and why it needs no reload.
    private static let notFollowed: [String: String] = [
        // This Mac's own records: local state, which import and Reset leave alone.
        "ForgottenGuardService.swift ForgottenHistoryEntry": "the stopped-work history is local state",
        "HomebrewAutoUpdater.swift state": "the run history is local state",
        "SpeedTestView.swift history": "the speed test history is local state",
        "SystemDataAutomationService.swift state": "the automation state is local state",
        "WindowArrangementService.swift store": "the saved window arrangements are local state",
        // Read again from the preferences right before it is changed and saved.
        "MouseScrolling.swift settings": "MouseScrollSettings.load saves a value it has just read, in the new form",
        "RemovedFeatureRecovery.swift settings": "reads Close Protection's settings at launch, changes one value and saves it",
        "MenuBarOrganizerService.swift next": "follows its keys with DefaultsKeyObserver and reads them again on each change",
        "AIUsageService.swift settings": "reloads its stored settings whenever another write changes them",
        "TextSnippetService.swift settings": "reads its keys when the module starts and follows them while it runs; the page is off otherwise",
        // A whole new value from the control the person used, not a kept copy.
        "SystemDataView.swift new": "the automation tab reads its key again with DefaultsKeyObserver.changes while it is shown",
        "PocketSettingsView.swift value": "saves the language the person picked",
        "KeepAwakeControls.swift idleOff": "saves the display choice the person picked",
        "TrackpadGestureService.swift TrackpadGesturePause": "saves a new pause, or its end, as a value on its own",
        // Debug-only checks run by the release scripts, never by a person.
        "AIUsageRuntimeAudit.swift bar": "a debug check that sets up the menu bar before it runs",
        "ApplicationUpdateRuntimeAudit.swift originalSettings": "a debug check that puts back the settings it changed",
    ]

    private struct SaveSite: Hashable {
        let file: String
        let receiver: String
        var name: String { "\(file) \(receiver)" }
    }

    private static var sourcesRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
    }

    /// `settings.save(to: defaults)`, `Type.save(value, to: defaults)` and `value(...).save(to: .standard)`; the
    /// receiver is the name right before `.save`.
    private static let savePattern = #"(\w+)\)?\.save\((?:[^()]*?, )?to:"#

    private func sources() throws -> [(file: String, text: String)] {
        let files = FileManager.default.enumerator(at: Self.sourcesRoot, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        XCTAssertFalse(files.isEmpty, "no sources at \(Self.sourcesRoot.path)")
        return try files.map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
    }

    private func saveSites(in text: String, file: String) throws -> Set<SaveSite> {
        let pattern = try NSRegularExpression(pattern: Self.savePattern)
        var sites = Set<SaveSite>()
        for line in text.split(separator: "\n") {
            let code = line.trimmingCharacters(in: .whitespaces)
            guard !code.hasPrefix("//"), !code.contains("func save") else { continue }
            let range = NSRange(code.startIndex..., in: code)
            for match in pattern.matches(in: code, range: range) {
                guard let receiver = Range(match.range(at: 1), in: code) else { continue }
                sites.insert(SaveSite(file: file, receiver: String(code[receiver])))
            }
        }
        return sites
    }

    /// `DefaultsKeyObserver.shared.follow([...], in: defaults, into: self, \.settings, ...)` in the same file.
    private func isFollowed(_ receiver: String, in text: String) -> Bool {
        text.range(of: #"follow\([^)]*\\\.\#(receiver)\b"#, options: .regularExpression) != nil
    }

    func testEverySavedSettingsCopyFollowsItsKeyOrSaysWhyNot() throws {
        var unfollowed = Set<String>()
        var all = Set<String>()
        for (file, text) in try sources() {
            for site in try saveSites(in: text, file: file) {
                all.insert(site.name)
                if !isFollowed(site.receiver, in: text) { unfollowed.insert(site.name) }
            }
        }
        XCTAssertFalse(all.isEmpty, "the scan found no save sites")
        let missing = unfollowed.subtracting(Self.notFollowed.keys).sorted()
        XCTAssertEqual(missing, [], "follow these with DefaultsKeyObserver.follow, or list them in notFollowed with the reason")
        let stale = Set(Self.notFollowed.keys).subtracting(unfollowed).sorted()
        XCTAssertEqual(stale, [], "no longer saved there, or now followed: remove them from notFollowed")
    }
}
