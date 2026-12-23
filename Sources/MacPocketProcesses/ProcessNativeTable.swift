import AppKit
import MacPocketCore
import SwiftUI
import MacPocketUI

/// AppKit provides virtualized rows and native column resizing for large process lists.
struct ProcessNativeTable: NSViewRepresentable {
    let entries: [ProcessEntry]
    @Binding var selection: Int32?
    /// Changes when a row is chosen from outside the table; the selected row is then scrolled into view.
    var revealRequest = 0
    let showUser: Bool
    let showThreads: Bool
    let showGrowth: Bool
    /// The working directory column: which project a `bun` or `node` belongs to.
    let showFolder: Bool
    /// The change of memory since the list was first shown, per row PID.
    let growth: [Int32: Int64]
    /// Which processes started a row's process.
    let origin: ProcessOrigin
    /// The icon of an application's process; other processes get a generic one.
    let icon: (ProcessEntry) -> NSImage?
    /// Application, background or system, for the "Tür" column.
    var kind: (ProcessEntry) -> ProcessKind = { _ in .background }
    /// The column the list is sorted by, so the header shows the arrow.
    let sortKey: String
    let sortAscending: Bool
    let canSignal: (ProcessEntry) -> Bool
    let requestTermination: (ProcessEntry, Bool) -> Void
    /// Whether "Notify When Finished" is on for a row, and turning it on or off.
    var isWatchedForFinish: (ProcessEntry) -> Bool = { _ in false }
    var toggleFinishWatch: (ProcessEntry) -> Void = { _ in }
    /// Whether the Keep Awake session follows a row's process, and starting or ending that.
    var isKeepingAwakeUntilExit: (ProcessEntry) -> Bool = { _ in false }
    var toggleKeepAwakeUntilExit: (ProcessEntry) -> Void = { _ in }
    /// Shows a sentence under the table when a menu action could not be done.
    /// Shows a menu action's failure under the table; nil clears it once a later action works.
    var report: (String?) -> Void = { _ in }
    let sort: (String, Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        let table = RowSelectingTableView()
        table.menuForRow = { [weak coordinator = context.coordinator] row in coordinator?.menu(forRow: row) }
        table.deleteRequest = { [weak coordinator = context.coordinator] row, force in coordinator?.requestTermination(row: row, force: force) }
        table.delegate = context.coordinator
        table.dataSource = context.coordinator
        table.style = .inset
        table.rowHeight = 20
        table.intercellSpacing = NSSize(width: 6, height: 0)
        table.usesAlternatingRowBackgroundColors = true
        table.setAccessibilityLabel(String(localized: "Süreç listesi"))
        table.allowsColumnReordering = true
        table.allowsMultipleSelection = false
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.autosaveName = "MacPocket.ProcessTable"
        table.autosaveTableColumns = true
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        // The card behind the table is the background: the table's own opaque white would show square corners.
        scroll.drawsBackground = false
        table.backgroundColor = .clear
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let table = scroll.documentView as? NSTableView else { return }
        let coordinator = context.coordinator
        let previous = coordinator.parent.entries
        let entriesChanged = previous != entries
        // Growth is recomputed apart from the entries (a reset changes it with the same entries).
        let growthChanged = coordinator.parent.growth != growth
        coordinator.largestMemory = entries.map(\.memoryBytes).max() ?? 0
        coordinator.cpuScale = ProcessCPUScale.load(from: .standard)
        coordinator.pruneIcons()
        // The same number of rows (the common case between samples, even when a CPU sort reorders them): refresh the
        // contents of the visible rows instead of tearing down and rebuilding every row view. Rows scrolled into view
        // later are built from the new entries anyway.
        let sameRows = entriesChanged && previous.count == entries.count
        coordinator.parent = self
        coordinator.updating = true
        defer { coordinator.updating = false }
        let columns: [(String, String, CGFloat)] = [
            ("name", String(localized: "Süreç"), 206), ("pid", "PID", 52),
        ] + (showUser ? [("user", String(localized: "Kullanıcı"), 80)] : []) + [
            ("kind", String(localized: "Tür"), 90), ("cpu", String(localized: "CPU %"), 86),
            ("memory", String(localized: "Bellek"), 104),
        ] + (showGrowth ? [("growth", String(localized: "Büyüme"), 80)] : []) + (showThreads ? [("threads", String(localized: "İş parç."), 56)] : [])
            + (showFolder ? [("folder", String(localized: "Klasör"), 160)] : [])
        let descriptor = NSSortDescriptor(key: sortKey, ascending: sortAscending)
        if table.sortDescriptors.first?.key != sortKey || table.sortDescriptors.first?.ascending != sortAscending {
            table.sortDescriptors = [descriptor]
        }
        let columnsChanged = Set(table.tableColumns.map { $0.identifier.rawValue }) != Set(columns.map { $0.0 })
        if columnsChanged {
            for column in table.tableColumns { table.removeTableColumn(column) }
            for (key, title, width) in columns {
                let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(key))
                column.title = title
                column.width = width
                column.minWidth = key == "name" ? 120 : 45
                // Extra width goes to the name column; number headers line up with their right-aligned
                // values.
                column.resizingMask = key == "name" ? [.autoresizingMask, .userResizingMask] : .userResizingMask
                if ["pid", "cpu", "memory", "growth", "threads"].contains(key) { column.headerCell.alignment = .right }
                column.headerToolTip = switch key {
                case "memory": String(localized: "Sürecin fiziksel bellek ayak izi: sıkıştırılan ve diske atılan sayfaları da sayar, paylaşılan sistem kitaplıklarını saymaz. Okunamadığında yerleşik bellek (RSS) gösterilir.")
                case "folder": String(localized: "Sürecin çalışma klasörü; yalnız senin süreçlerin için okunabilir.")
                case "kind": String(localized: "Uygulama, senin arka plan sürecin ya da sisteme veya başka bir hesaba ait süreç.")
                case "growth": String(localized: "Listenin ilk gösterildiği andan beri bellek ayak izindeki değişim; bu bir sızıntı kanıtı değil, eğilim göstergesidir.")
                default: nil
                }
                if key != "threads", key != "folder", key != "kind" {
                    column.sortDescriptorPrototype = NSSortDescriptor(key: key, ascending: key == "name")
                }
                table.addTableColumn(column)
            }
        }
        // The scale is a setting: the tooltip follows it on every update, not only when the columns are built.
        table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("cpu"))?.headerToolTip = ProcessCPUScale.load(from: .standard)
            .columnTooltip(logicalCPUCount: ProcessInfo.processInfo.activeProcessorCount)
        if columnsChanged || (entriesChanged && !sameRows) {
            table.reloadData()
        } else if sameRows || growthChanged {
            let visible = table.rows(in: table.visibleRect)
            if visible.length > 0 {
                table.reloadData(forRowIndexes: IndexSet(integersIn: visible.location..<NSMaxRange(visible)),
                                 columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
            }
        }
        if let selection, let row = entries.firstIndex(where: { $0.pid == selection }) {
            if table.selectedRow != row { table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
            // Only on request: a CPU sort moves the selected row every sample, and following it would fight the scroll.
            if coordinator.revealedRequest != revealRequest {
                coordinator.revealedRequest = revealRequest
                table.scrollRowToVisible(row)
            }
        } else if table.selectedRow != -1 { table.deselectAll(nil) }
    }

    /// A right click selects the row under the pointer and builds the menu for that row, so the menu never acts
    /// on the previously selected one. Delete (or ⌘⌫, or ⌦) asks to end the selected process, ⌥ with it to force it;
    /// both go through the same confirmation as the buttons.
    final class RowSelectingTableView: NSTableView {
        var menuForRow: ((Int) -> NSMenu?)?
        var deleteRequest: ((_ row: Int, _ force: Bool) -> Void)?

        override func keyDown(with event: NSEvent) {
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard Self.deleteKeys.contains(event.keyCode), modifiers.isSubset(of: [.command, .option]),
                  selectedRow >= 0, let deleteRequest else {
                super.keyDown(with: event)
                return
            }
            deleteRequest(selectedRow, modifiers.contains(.option))
        }

        /// Delete (backspace) and forward delete.
        static let deleteKeys: Set<UInt16> = [51, 117]

        override func menu(for event: NSEvent) -> NSMenu? {
            let row = row(at: convert(event.locationInWindow, from: nil))
            guard row >= 0 else { return nil }
            if !selectedRowIndexes.contains(row) { selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
            return menuForRow?(row)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var parent: ProcessNativeTable
        var updating = false
        /// The last `revealRequest` the table scrolled for.
        var revealedRequest = 0
        /// The biggest memory size in the list: a memory bar is full for it.
        var largestMemory: UInt64 = 0
        var cpuScale = ProcessCPUScale.wholeMac
        /// Icons of application processes only, so a process that becomes an application later gets its icon.
        private var icons: [String: NSImage] = [:]
        private static let genericIcon = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)

        /// Bounded: a long session sees many short-lived applications.
        func pruneIcons() { if icons.count > 256 { icons.removeAll() } }
        init(_ parent: ProcessNativeTable) { self.parent = parent }
        func numberOfRows(in tableView: NSTableView) -> Int { parent.entries.count }

        // MARK: Context menu

        /// Asks to end the row's process; a process MacPocket can't end gets the system beep instead of a dialog.
        func requestTermination(row: Int, force: Bool) {
            guard parent.entries.indices.contains(row) else { return }
            let entry = parent.entries[row]
            guard parent.canSignal(entry) else { NSSound.beep(); return }
            parent.requestTermination(entry, force)
        }

        func menu(forRow row: Int) -> NSMenu? {
            guard parent.entries.indices.contains(row) else { return nil }
            let entry = parent.entries[row]
            let menu = NSMenu()
            let signal = parent.canSignal(entry)
            // The keys shown are the table's own (see `RowSelectingTableView.keyDown`).
            let end = item(String(localized: "Sonlandır"), #selector(terminate(_:)), entry, enabled: signal)
            end.keyEquivalent = "\u{8}"
            end.keyEquivalentModifierMask = []
            menu.addItem(end)
            let force = item(String(localized: "Zorla Sonlandır"), #selector(forceTerminate(_:)), entry, enabled: signal)
            force.keyEquivalent = "\u{8}"
            force.keyEquivalentModifierMask = [.option]
            menu.addItem(force)
            menu.addItem(.separator())
            // The watch re-checks the identity with a read macOS refuses for another account's process.
            let watch = item(String(localized: "Bitince Bildir"), #selector(toggleFinishWatch(_:)), entry,
                             enabled: parent.kind(entry) != .system)
            watch.state = parent.isWatchedForFinish(entry) ? .on : .off
            menu.addItem(watch)
            // Same exit watch, so the same limit for another account's processes.
            let awake = item(String(localized: "Bitene Kadar Uyanık Tut"), #selector(toggleKeepAwakeUntilExit(_:)), entry,
                             enabled: parent.kind(entry) != .system)
            awake.state = parent.isKeepingAwakeUntilExit(entry) ? .on : .off
            menu.addItem(awake)
            menu.addItem(.separator())
            if !entry.command.isEmpty {
                menu.addItem(item(String(localized: "Finder’da Göster"), #selector(reveal(_:)), entry, enabled: true))
            }
            if ProcessFolder.workingDirectory(of: entry) != nil {
                menu.addItem(item(String(localized: "Klasörü Finder’da Göster"), #selector(revealFolder(_:)), entry, enabled: true))
                addOpenerMenu(String(localized: "Terminalde Aç"), ProjectOpener.installedTerminals, entry, to: menu)
                addOpenerMenu(String(localized: "Düzenleyicide Aç"), ProjectOpener.installedEditors, entry, to: menu)
            }
            menu.addItem(item(String(localized: "PID’yi Kopyala"), #selector(copyPID(_:)), entry, enabled: true))
            if !entry.command.isEmpty {
                menu.addItem(item(String(localized: "Yolu Kopyala"), #selector(copyPath(_:)), entry, enabled: true))
            }
            // Only the user's own processes; the arguments are read when chosen and not kept.
            menu.addItem(item(String(localized: "Komut Satırını Kopyala"), #selector(copyCommandLine(_:)), entry,
                              enabled: entry.identity.effectiveUserID == getuid()))
            return menu
        }

        /// "Terminalde Aç ▸ Terminal, iTerm2": the working folder in one of the installed apps, as Projects offers it.
        private func addOpenerMenu(_ title: String, _ openers: [ProjectOpener], _ entry: ProcessEntry, to menu: NSMenu) {
            guard !openers.isEmpty else { return }
            let submenu = NSMenu()
            for opener in openers {
                let choice = item(opener.name, #selector(openFolder(_:)), entry, enabled: true)
                choice.representedObject = opener.rawValue
                submenu.addItem(choice)
            }
            let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            parent.submenu = submenu
            menu.addItem(parent)
        }

        private func item(_ title: String, _ action: Selector, _ entry: ProcessEntry, enabled: Bool) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: enabled ? action : nil, keyEquivalent: "")
            item.target = self
            item.tag = Int(entry.pid)
            return item
        }

        /// The row's process by PID, looked up again when the item is chosen: the list may have refreshed.
        private func entry(of item: NSMenuItem) -> ProcessEntry? { parent.entries.first { Int($0.pid) == item.tag } }
        @objc private func terminate(_ item: NSMenuItem) { entry(of: item).map { parent.requestTermination($0, false) } }
        @objc private func forceTerminate(_ item: NSMenuItem) { entry(of: item).map { parent.requestTermination($0, true) } }
        @objc private func toggleFinishWatch(_ item: NSMenuItem) { entry(of: item).map { parent.toggleFinishWatch($0) } }
        @objc private func toggleKeepAwakeUntilExit(_ item: NSMenuItem) { entry(of: item).map { parent.toggleKeepAwakeUntilExit($0) } }

        @objc private func revealFolder(_ item: NSMenuItem) {
            guard let entry = entry(of: item), let folder = ProcessFolder.workingDirectory(of: entry) else { return }
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder, isDirectory: true)])
        }
        @objc private func reveal(_ item: NSMenuItem) {
            guard let entry = entry(of: item) else { return }
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: entry.command)])
        }
        @objc private func openFolder(_ item: NSMenuItem) {
            guard let entry = entry(of: item), let folder = ProcessFolder.workingDirectory(of: entry),
                  let opener = (item.representedObject as? String).flatMap(ProjectOpener.init(rawValue:)) else { return }
            let report = parent.report
            report(nil)
            opener.open(folder) { report($0) }
        }
        @objc private func copyCommandLine(_ item: NSMenuItem) {
            guard let entry = entry(of: item) else { return }
            guard let line = ProcessCommandLine.read(entry) else {
                parent.report(String(localized: "\(entry.name) sürecinin komut satırı okunamadı; süreç kapanmış olabilir."))
                return
            }
            parent.report(nil)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(line, forType: .string)
        }
        @objc private func copyPID(_ item: NSMenuItem) {
            guard let entry = entry(of: item) else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(String(entry.pid), forType: .string)
        }
        @objc private func copyPath(_ item: NSMenuItem) {
            guard let entry = entry(of: item), !entry.command.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(entry.command, forType: .string)
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard parent.entries.indices.contains(row), let key = tableColumn?.identifier.rawValue else { return nil }
            let entry = parent.entries[row]
            let id = NSUserInterfaceItemIdentifier("cell-" + key)
            let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? ProcessCellView) ?? Self.makeCell(id, key: key)
            guard let label = cell.textField else { return cell }
            let numeric = ["pid", "cpu", "memory", "growth", "threads"].contains(key)
            label.font = numeric ? Self.numberFont : Self.textFont
            label.alignment = numeric ? .right : .left
            label.textColor = .secondaryLabelColor
            label.lineBreakMode = .byTruncatingTail
            cell.toolTip = nil
            cell.barFraction = 0
            switch key {
            case "name":
                let details = ShortLivedCPUText.help(entry, origin: parent.origin.path(to: entry))
                cell.name = ProcessCellView.Name(text: entry.name, note: ShortLivedCPUText.note(entry))
                cell.toolTip = [entry.name, entry.command, details ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
                label.setAccessibilityLabel([entry.name, details ?? ""].filter { !$0.isEmpty }.joined(separator: ". "))
                let appIcon = applicationIcon(entry)
                cell.imageView?.image = appIcon ?? Self.genericIcon
                cell.imageView?.contentTintColor = appIcon == nil ? .tertiaryLabelColor : nil
            case "pid": label.stringValue = String(entry.pid)
            case "user": label.stringValue = entry.user
            case "kind":
                let kind = parent.kind(entry)
                label.stringValue = ProcessKindText.title(kind, canTerminate: entry.canTerminate)
                cell.toolTip = ProcessKindText.help(kind, canTerminate: entry.canTerminate)
            case "cpu":
                label.stringValue = entry.cpuSampleAvailable ? pocketProcessCPU(entry.cpuPercent) : "—"
                // The bar shows the number: a full bar is 100 % in the scale the column uses.
                cell.barFraction = entry.cpuSampleAvailable
                    ? min(1, cpuScale.value(entry.cpuPercent, logicalCPUCount: ProcessInfo.processInfo.activeProcessorCount) / 100) : 0
                cell.barColor = .systemBlue
            case "memory":
                label.stringValue = entry.memorySampleAvailable ? pocketBytes(entry.memoryBytes) : "—"
                cell.toolTip = entry.memoryIsResidentSize ? String(localized: "Ayak izi okunamadı; yerleşik bellek (RSS) gösteriliyor.") : nil
                cell.barFraction = entry.memorySampleAvailable && largestMemory > 0
                    ? Double(entry.memoryBytes) / Double(largestMemory) : 0
                cell.barColor = .systemPurple
            case "growth":
                let delta = parent.growth[entry.pid]
                label.stringValue = delta.map(ProcessGrowth.text) ?? "—"
                // Growth beyond 50 MB is worth a look.
                cell.valueTone = (delta ?? 0) > 50_000_000 ? .warning : .neutral
            case "threads": label.stringValue = entry.threadCount.map { String($0) } ?? "—"
            case "folder":
                let folder = ProcessFolder.workingDirectory(of: entry)
                label.stringValue = folder.map { ProcessFolder.display($0) } ?? "—"
                label.lineBreakMode = .byTruncatingHead
                cell.toolTip = folder
            default: label.stringValue = "—"
            }
            return cell
        }

        private func applicationIcon(_ entry: ProcessEntry) -> NSImage? {
            let key = "\(entry.pid)-\(entry.identity.startSeconds)"
            if let cached = icons[key] { return cached }
            guard let image = parent.icon(entry) else { return nil }
            icons[key] = image
            return image
        }

        private static let textFont = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        private static let numberFont = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)

        /// Cell view with a vertically centered, truncating label; the name column also has an icon, the CPU and
        /// memory columns a proportional bar behind the number.
        private static func makeCell(_ id: NSUserInterfaceItemIdentifier, key: String) -> ProcessCellView {
            let cell = ProcessCellView()
            cell.identifier = id
            let label = NSTextField(labelWithString: "")
            label.lineBreakMode = .byTruncatingTail
            label.cell?.truncatesLastVisibleLine = true
            label.translatesAutoresizingMaskIntoConstraints = false
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            cell.addSubview(label)
            cell.textField = label
            var leading = label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2)
            if key == "name" {
                let imageView = NSImageView()
                imageView.translatesAutoresizingMaskIntoConstraints = false
                imageView.imageScaling = .scaleProportionallyUpOrDown
                cell.addSubview(imageView)
                cell.imageView = imageView
                NSLayoutConstraint.activate([
                    imageView.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                    imageView.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    imageView.widthAnchor.constraint(equalToConstant: 16),
                    imageView.heightAnchor.constraint(equalToConstant: 16),
                ])
                leading = label.leadingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 6)
            }
            NSLayoutConstraint.activate([
                leading,
                label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }
        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !updating, let table = notification.object as? NSTableView else { return }
            let row = table.selectedRow
            let pid = parent.entries.indices.contains(row) ? parent.entries[row].pid : nil
            parent.selection = pid
        }
        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !updating, let descriptor = tableView.sortDescriptors.first, let key = descriptor.key else { return }
            parent.sort(key, descriptor.ascending)
        }
    }
}

/// A table cell that can draw a proportional bar behind its number.
final class ProcessCellView: NSTableCellView {
    var barFraction: Double = 0 { didSet { if barFraction != oldValue { needsDisplay = true } } }
    var barColor: NSColor = .systemBlue { didSet { needsDisplay = true } }
    /// Set by a column whose value can stand out; nil leaves the label's own color.
    var valueTone: PocketTone? { didSet { colorValue() } }
    /// AppKit changes it with the row's selection, without asking for the cell again.
    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            colorValue()
            showName()
        }
    }

    /// The name column's text: the process's name and a quieter note after it.
    struct Name: Equatable {
        let text: String
        let note: String?
    }
    var name: Name? { didSet { showName() } }

    private func showName() {
        guard let name else { return }
        textField?.attributedStringValue = Self.nameText(name, selected: backgroundStyle == .emphasized)
    }

    static func nameText(_ name: Name, selected: Bool) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        // Reverse-DNS names differ at the end ("com.apple.appkit.xpc.openAndSavePanelService"); a note gives way first.
        style.lineBreakMode = name.note == nil ? .byTruncatingMiddle : .byTruncatingTail
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        func color(_ normal: NSColor) -> NSColor { selected ? .alternateSelectedControlTextColor : normal }
        let text = NSMutableAttributedString(string: name.text, attributes: [.font: font, .paragraphStyle: style, .foregroundColor: color(.labelColor)])
        if let note = name.note {
            text.append(NSAttributedString(string: " " + note, attributes: [.font: font, .paragraphStyle: style,
                                                                            .foregroundColor: color(.secondaryLabelColor)]))
        }
        return text
    }

    private func colorValue() {
        guard let valueTone else { return }
        textField?.textColor = Self.valueColor(valueTone, selected: backgroundStyle == .emphasized)
    }

    static func valueColor(_ tone: PocketTone, selected: Bool) -> NSColor {
        guard tone != .neutral else { return .secondaryLabelColor }
        return selected ? .alternateSelectedControlTextColor : NSColor(tone.readableTextColor)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard barFraction > 0 else { return }
        let bar = NSRect(x: 2, y: 3, width: max(2, (bounds.width - 4) * barFraction), height: bounds.height - 6)
        barColor.withAlphaComponent(0.22).setFill()
        NSBezierPath(roundedRect: bar, xRadius: 3, yRadius: 3).fill()
    }
}
