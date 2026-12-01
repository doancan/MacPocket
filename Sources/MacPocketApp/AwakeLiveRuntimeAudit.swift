#if DEBUG
import AppKit
import Darwin
import IOKit.pwr_mgt
import MacPocketCore

/// Drives Keep Awake and the Stats Bar options in the running app: the real status items, the real
/// `SleepController` and this process's power assertions. Writes a JSON report and the items' images next to
/// it. Run in the Dev build (its own defaults): `MacPocket Dev --audit-awake-live <report.json>`.
@MainActor enum AwakeLiveRuntimeAudit {
    private static var state: PocketApplicationState { PocketApplicationState.shared }

    static func run(destination: URL) async {
        let model = state.model, store = MenuBarSettingsStore.shared, items = state.statusItem
        let directory = destination.deletingLastPathComponent()
        let original = store.preferences
        let savedDisplay = UserDefaults.standard.object(forKey: PocketModel.awakeDisplayKey)
        var checks: [String: Bool] = [:]
        var notes: [String: String] = [:]
        defer {
            store.preferences = original
            if let savedDisplay { UserDefaults.standard.set(savedDisplay, forKey: PocketModel.awakeDisplayKey) }
            else { UserDefaults.standard.removeObject(forKey: PocketModel.awakeDisplayKey) }
        }
        let awake = MenuBarModule.awake.rawValue

        // The Keep Awake item on, with a symbol style the audit can read.
        store.preferences.visible = true
        store.preferences.enabled.insert(.awake)
        store.preferences.ownItems.insert(.awake)
        store.preferences.iconsOnly = false
        store.preferences.awakeSymbol = .cup
        store.preferences.awakeRightClickToggles = false
        await model.stopAwake()
        await settle()
        checks["itemExists"] = items.diagnosticKeys.contains(awake)
        let offLabel = items.diagnosticItem(awake).label ?? ""
        save(items.diagnosticItem(awake).image, "item-off", in: directory)

        // 1. Started from the Power page path, system only.
        let started = await model.startAwake(duration: 600, display: false)
        await settle()
        let onLabel = items.diagnosticItem(awake).label ?? ""
        save(items.diagnosticItem(awake).image, "item-on", in: directory)
        checks["startCreatesSession"] = started != nil && model.awakeSession?.id == started?.id
        checks["itemFollowsStart"] = onLabel != offLabel && !onLabel.isEmpty
        checks["systemAssertionOnly"] = assertionTypes(started) == [kIOPMAssertionTypePreventUserIdleSystemSleep as String]
        notes["labelOff"] = offLabel
        notes["labelOn"] = onLabel

        // 2. The display switch changes the running session in place (the reported bug).
        await model.setAwakeDisplay(true)
        await settle()
        checks["displaySameSession"] = model.awakeSession?.id == started?.id && model.awakeSession?.endsAt == started?.endsAt
        checks["displayOnInSession"] = model.awakeSession?.keepDisplayAwake == true
        checks["displayAssertionAdded"] = assertionTypes(started) == [kIOPMAssertionTypePreventUserIdleSystemSleep as String,
                                                                      kIOPMAssertionTypePreventUserIdleDisplaySleep as String]
        await model.setAwakeDisplay(false)
        await settle()
        checks["displayAssertionReleased"] = assertionTypes(started) == [kIOPMAssertionTypePreventUserIdleSystemSleep as String]
        checks["displayOffSameSession"] = model.awakeSession?.id == started?.id

        // 3. Another symbol redraws the item.
        let cupImage = items.diagnosticItem(awake).image?.tiffRepresentation
        store.preferences.awakeSymbol = .moon
        await settle()
        let moonImage = items.diagnosticItem(awake).image
        save(moonImage, "item-moon", in: directory)
        checks["symbolRedraws"] = moonImage?.tiffRepresentation != cupImage

        // 4. Icons only narrows the item to its symbol; turning it off brings the style back.
        let regularWidth = items.diagnosticItem(awake).image?.size.width ?? 0
        store.preferences.iconsOnly = true
        await settle()
        let iconWidth = items.diagnosticItem(awake).image?.size.width ?? 0
        save(items.diagnosticItem(awake).image, "item-icons-only", in: directory)
        if let grouped = items.diagnosticKeys.first(where: { MenuBarModule(rawValue: $0) == nil }) {
            save(items.diagnosticItem(grouped).image, "grouped-icons-only", in: directory)
        }
        checks["iconsOnlyNarrower"] = iconWidth > 0 && iconWidth < regularWidth
        store.preferences.iconsOnly = false
        await settle()
        checks["iconsOnlyRestores"] = abs((items.diagnosticItem(awake).image?.size.width ?? 0) - regularWidth) < 0.5
        notes["widths"] = "\(regularWidth) → \(iconWidth)"

        // 5. Right click toggles with the last duration.
        store.preferences.awakeRightClickToggles = true
        items.diagnosticRightClick(awake)
        await settle()
        checks["rightClickStops"] = model.awakeSession == nil
        items.diagnosticRightClick(awake)
        await settle()
        let toggled = model.awakeSession
        checks["rightClickStartsLastDuration"] = toggled.map { abs(($0.endsAt?.timeIntervalSince($0.startedAt) ?? 0) - 600) < 2 } ?? false
        await model.stopAwake()
        await settle()
        checks["stopReleasesEverything"] = model.awakeSession == nil && assertionTypes(toggled).isEmpty

        // 6. The grouped panel's tabs follow icons only.
        store.preferences.layout = .grouped
        store.preferences.enabled.formUnion([.cpu, .memory, .disk, .network])
        store.preferences.iconsOnly = true
        await settle()
        if let grouped = items.diagnosticKeys.first(where: { MenuBarModule(rawValue: $0) == nil }),
           let view = items.diagnosticShowPopover(grouped) {
            try? await Task.sleep(for: .milliseconds(800))
            checks["panelOpens"] = view.window?.isVisible == true
            save(snapshot(view), "panel-icons-only", in: directory)
            items.closeDiagnosticPopover()
        } else {
            checks["panelOpens"] = false
        }
        store.preferences.iconsOnly = false

        let report: [String: Any] = ["checks": checks, "notes": notes, "passed": !checks.isEmpty && checks.values.allSatisfy { $0 }]
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: destination, options: .atomic)
        }
    }

    /// Lets observation and the status items catch up.
    private static func settle() async { try? await Task.sleep(for: .milliseconds(400)) }

    /// Types of this process's assertions that belong to `session`, sorted system first.
    private static func assertionTypes(_ session: AwakeSession?) -> [String] {
        guard let session else { return [] }
        var raw: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&raw) == kIOReturnSuccess, let byProcess = raw?.takeRetainedValue() as NSDictionary? else { return [] }
        let mine = byProcess[NSNumber(value: getpid())] as? [[String: Any]] ?? []
        return mine.filter { ($0[kIOPMAssertionNameKey as String] as? String)?.contains(session.id.uuidString) == true }
            .compactMap { $0[kIOPMAssertionTypeKey as String] as? String }
            .sorted { $0.contains("System") && !$1.contains("System") }
    }

    private static func snapshot(_ view: NSView) -> NSImage? {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(bitmap)
        return image
    }

    private static func save(_ image: NSImage?, _ name: String, in directory: URL) {
        guard let image, let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: directory.appendingPathComponent(name + ".png"))
    }
}
#endif
