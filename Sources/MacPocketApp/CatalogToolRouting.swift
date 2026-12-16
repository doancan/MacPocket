import AppKit
import MacPocketCore

extension PocketModel {
    func openCatalogTool(_ id: String) {
        if let tab = NetworkTab(rawValue: id) { navigation.open(tab); return }
        if let section = ApplicationsSection(rawValue: id) { applications.section = section; navigation.select(.applications); return }
        if let tab = DiskManagerTab(stored: id) { navigation.open(tab); return }
        if let tab = DeveloperTab(rawValue: id) { navigation.open(tab); return }
        switch id {
        case "keep-awake": navigation.select(.power)
        case "command-bar": navigation.open(.commandBar)
        case "shelf": navigation.open(.shelf)
        case "dock-preview": navigation.open(.dockPreview)
        case "text-snippets": navigation.open(.textSnippets)
        case "practical-tools": navigation.open(.practical)
        case "screen-cleaning": navigation.open(.screenCleaning)
        case "quick-actions": navigation.open(.quickActions)
        case "quit-guard": navigation.open(.quitGuard)
        case "brightness": navigation.open(.brightness)
        case "freezer": navigation.open(.freezer)
        case "screen-grab": navigation.open(.screenGrab)
        case "mouse": navigation.open(.mouse)
        // Former separate mouse tools, now tabs of Fare; their ids stay valid for links, favorites and recents.
        case "mouse-buttons": navigation.open(MouseTab.buttons)
        case "mouse-scroll": navigation.open(MouseTab.scrolling)
        case "trackpad": navigation.open(.trackpad)
        case "audio": navigation.open(.audio)
        case "mixer": navigation.open(.mixer)
        case "recorder": navigation.open(.recorder)
        case "screenshot": navigation.open(.screenshot)
        // The former Bluetooth Pilleri tool lives in the Stats Bar's Bluetooth module.
        case "bluetooth-battery": navigation.openMenuBar(module: .bluetooth)
        case "displays": navigation.open(.displays)
        case "menu-bar-organizer": navigation.open(.menuBarOrganizer)
        // The former Kablo Etki Haritası is the inspector of USB ve Thunderbolt.
        case "peripherals", "cable-impact": navigation.open(.peripherals)
        // Former tools, now part of Disk Yöneticisi; their ids stay valid for links, favorites and recents.
        case "usb-eject", "disk-health": navigation.open(DiskManagerTab.overview)
        case "power-schedule": navigation.open(.powerSchedule)
        case "startup-items": navigation.open(.startupItems)
        case "maintenance": navigation.open(.maintenance)
        case "task-manager": navigation.open(PerformanceTab.processes)
        // The former Sistem Raporları tool: Sistem İzleme shows the same data structured.
        case "system-reports": navigation.open(PerformanceTab.overview)
        case "window-switcher": navigation.open(.windowSwitcher)
        case "hidden-settings": navigation.open(.hiddenSettings)
        case "clipboard": navigation.open(.clipboard)
        case "window-layout": navigation.open(.windowLayout)
        // Former file tools: the map tab opens on the view that did their job.
        case "downloads":
            areaMap.use(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true), mode: .large)
            navigation.open(DiskManagerTab.lens)
        case "duplicates":
            areaMap.mode = .duplicates
            navigation.open(DiskManagerTab.lens)
        case "large-old":
            areaMap.mode = .stale
            navigation.open(DiskManagerTab.lens)
        case "trash": navigation.open(DiskManagerTab.systemData)
        default: break
        }
    }
}
