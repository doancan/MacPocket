import AppKit
import MacPocketShared
import ObjectiveC
import XCTest
@testable import MacPocketApp

/// ⌘H hides MacPocket; an overlay shown afterwards (the brightness indicator, the shelf, the command bar, …)
/// must appear on its own instead of unhiding the main window with it.
@MainActor
final class OverlayPanelTests: XCTestCase {
    func testOverlayPanelIsNotHidableWhilePlainPanelIs() {
        let overlay = OverlayPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        let plain = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        XCTAssertFalse(overlay.canHide)
        XCTAssertTrue(plain.canHide)
    }

    func testEveryPanelClassOfTheAppIsAnOverlayPanel() {
        let panelClasses = Self.appPanelClasses()
        let names = Set(panelClasses.map { String(describing: $0) })
        // Guards against an empty scan passing vacuously: these live in both app modules.
        XCTAssertTrue(names.isSuperset(of: ["BrightnessHUDPanel", "ShelfWindow", "CommandBarWindow", "QuickConnectPanel"]),
                      "found \(names.sorted())")
        let hidable = panelClasses.filter { !$0.isSubclass(of: OverlayPanel.self) }.map { String(reflecting: $0) }
        XCTAssertEqual(hidable, [], "Panels must subclass OverlayPanel so they show without unhiding MacPocket")
    }

    /// Walks the superclass chain without messaging the class, so unrelated runtime classes are never initialized.
    private static func inherits(_ cls: AnyClass, from ancestor: AnyClass) -> Bool {
        var current: AnyClass? = class_getSuperclass(cls)
        while let next = current {
            if next === ancestor { return true }
            current = class_getSuperclass(next)
        }
        return false
    }

    /// NSPanel subclasses declared in MacPocket's own modules.
    private static func appPanelClasses() -> [AnyClass] {
        var count: UInt32 = 0
        guard let list = objc_copyClassList(&count) else { return [] }
        defer { free(UnsafeMutableRawPointer(list)) }
        let modules = ["MacPocketApp.", "MacPocketSSH."]
        return UnsafeBufferPointer(start: list, count: Int(count)).filter { cls in
            guard Self.inherits(cls, from: NSPanel.self), cls !== OverlayPanel.self else { return false }
            let name = String(reflecting: cls)
            return modules.contains { name.hasPrefix($0) }
        }
    }
}
