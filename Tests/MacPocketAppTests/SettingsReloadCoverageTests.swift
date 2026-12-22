import Foundation
import XCTest

/// Settings › Import and Reset write the stored preferences directly. A type that keeps a decoded copy of its
/// settings and saves the whole copy later writes the older values back over them unless it follows its key
/// (`DefaultsKeyObserver.follow`). There is no list of every settings key to check against: transfer takes any
/// `MacPocket.` or `switcher.` key that is not local state. So this reads the sources for every place a value is
/// saved, as `value.save(to:)` or as `JSONEncoder().encode(value)` written to the preferences, and requires each to
/// be followed in the same file or listed below with the reason. Values written directly (`set(Array(x), ...)`)
/// and copies kept by a caller of a store function are outside what it can see.
final class SettingsReloadCoverageTests: XCTestCase {
    /// "File.swift receiver" for each save site that needs no reload, and why.
    private static let notFollowed: [String: String] = [
        // This Mac's own records: local state, which import and Reset leave alone.
        "AppFreezerController.swift entries": "the frozen apps record is local state",
        "ConnectionDiagnosisView.swift log": "the outage log is local state",
        "ForgottenGuardService.swift ForgottenHistoryEntry": "the stopped-work history is local state",
        "ForgottenGuardService.swift entries": "the stopped-work history is local state",
        "HomebrewAutoUpdater.swift state": "the run history is local state",
        "HomebrewModel.swift record": "the last doctor result is local state",
        "LANScannerView.swift known": "the known devices are local state",
        "MaintenanceView.swift stored": "the last maintenance run is local state",
        "MicrophoneMute.swift entries": "the restore marker is local state",
        "PointerAdjustment.swift entries": "the restore marker is local state",
        "SpeedTestView.swift history": "the speed test history is local state",
        "SystemDataAutomationService.swift state": "the automation state is local state",
        "WhatsNewModel.swift card": "the What's New card is local state",
        "WindowArrangementService.swift store": "the saved window arrangements are local state",
        // Read again from the preferences right before it is changed and saved.
        "MouseScrolling.swift settings": "MouseScrollSettings.load saves a value it has just read, in the new form",
        "RemovedFeatureRecovery.swift settings": "reads Close Protection's settings at launch, changes one value and saves it",
        "MenuBarOrganizerService.swift next": "follows its keys with DefaultsKeyObserver and reads them again on each change",
        "AIUsageService.swift settings": "reloads its stored settings whenever another write changes them",
        "TextSnippetService.swift settings": "reads its keys when the module starts and follows them while it runs; the page is off otherwise",
        "SystemDataView.swift new": "the automation tab reads its key again with DefaultsKeyObserver.changes while it is shown",
        // A whole value of its own, from the control the person used or the caller, not a kept copy of several.
        "PocketSettingsView.swift value": "saves the language the person picked",
        "KeepAwakeControls.swift idleOff": "saves the display choice the person picked",
        "TrackpadGestureService.swift TrackpadGesturePause": "saves a new pause, or its end, as a value on its own",
        "TrackpadGestureManagement.swift pause": "saves a new pause, or its end, as a value on its own",
        "WeatherService.swift location": "saves the location the person picked, a value on its own",
        "ShelfService.swift shortcut": "the shortcut is a value on its own, saved when it is changed",
        "CommandBarService.swift shortcut": "the shortcut is a value on its own, saved when it is changed",
        "SwitcherActionBinding.swift bindings": "a store function that validates and saves the value it is given",
        "SwitcherExceptions.swift rules": "a store function that validates and saves the value it is given",
        // Debug-only checks run by the release scripts, never by a person.
        "AIUsageRuntimeAudit.swift bar": "a debug check that sets up the menu bar before it runs",
        "ApplicationUpdateRuntimeAudit.swift originalSettings": "a debug check that puts back the settings it changed",
        "SwitcherTransferRuntimeAudit.swift bindings": "a debug check that writes its own fixtures",
        "SwitcherTransferRuntimeAudit.swift rules": "a debug check that writes its own fixtures",
        "SwitcherTransferRuntimeAudit.swift shortcuts": "a debug check that writes its own fixtures",
    ]

    /// Save sites with the same defect that this change does not fix yet: each keeps a copy loaded once and saves it
    /// whole, or is a record of this Mac that should be local state. Listed so a new site still fails the test;
    /// remove an entry when it is followed (or made local state).
    private static let knownNotFollowed: [String: String] = [
        "BluetoothBatteryService.swift settings": "loaded once, saved whole on each change",
        "DisplayBrightnessService.swift settings": "loaded once, saved whole on each change",
        "FanControlService.swift profile": "loaded once, saved whole on each change",
        "InternetControlModel.swift policy": "loaded once, saved whole on each rule change",
        "LANScannerView.swift custom": "loaded once, saved whole on each range change",
        "MenuBarInsightViews.swift items": "launcher favorites loaded once, saved whole on each change",
        "MonitorVolumeService.swift settings": "loaded once, saved whole on each change",
        "ScreenGrabView.swift settings": "loaded once, saved whole on each change",
        "SystemDataViewModel.swift state": "the page's tab, sort and open groups, loaded once and saved whole",
        "WeatherService.swift basket": "the weather sources, loaded once and saved whole on each change",
        "DesktopTidyService.swift keptBack": "files on this Mac's Desktop: should be local state",
        "DesktopTidyService.swift run": "the last Desktop tidy on this Mac: should be local state",
        "NightModeService.swift state": "the Night Shift snapshot that undoes a change after a crash: should be local state",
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
    /// `JSONEncoder().encode(value)` on a line that, or whose next line, writes the preferences with `set(`. A type
    /// encoding `self` is its own save function, which the first pattern covers at its call sites.
    private static let encodePattern = #"JSONEncoder\(\)\.encode\((\w+)\)"#

    private func sources() throws -> [(file: String, text: String)] {
        let files = FileManager.default.enumerator(at: Self.sourcesRoot, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        XCTAssertFalse(files.isEmpty, "no sources at \(Self.sourcesRoot.path)")
        return try files.map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
    }

    private func saveSites(in text: String, file: String) throws -> Set<SaveSite> {
        let save = try NSRegularExpression(pattern: Self.savePattern)
        let encode = try NSRegularExpression(pattern: Self.encodePattern)
        let lines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        var sites = Set<SaveSite>()
        for (index, code) in lines.enumerated() where !code.hasPrefix("//") {
            let next = index + 1 < lines.count ? lines[index + 1] : ""
            let writesDefaults = code.contains(".set(") || next.contains(".set(")
            var receivers = code.contains("func save") ? [] : matches(of: save, in: code)
            if writesDefaults { receivers += matches(of: encode, in: code).filter { $0 != "self" } }
            sites.formUnion(receivers.map { SaveSite(file: file, receiver: $0) })
        }
        return sites
    }

    private func matches(of pattern: NSRegularExpression, in code: String) -> [String] {
        pattern.matches(in: code, range: NSRange(code.startIndex..., in: code)).compactMap { match in
            Range(match.range(at: 1), in: code).map { String(code[$0]) }
        }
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
        XCTAssertTrue(all.contains("QuitGuardService.swift settings"), "the scan no longer finds a known save site")
        let listed = Set(Self.notFollowed.keys).union(Self.knownNotFollowed.keys)
        XCTAssertTrue(Set(Self.notFollowed.keys).isDisjoint(with: Self.knownNotFollowed.keys))
        let missing = unfollowed.subtracting(listed).sorted()
        XCTAssertEqual(missing, [], "follow these with DefaultsKeyObserver.follow, or list them in notFollowed with the reason")
        let stale = listed.subtracting(unfollowed).sorted()
        XCTAssertEqual(stale, [], "no longer saved there, or now followed: remove them from the lists")
    }
}
