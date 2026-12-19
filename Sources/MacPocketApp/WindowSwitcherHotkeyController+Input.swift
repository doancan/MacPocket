import AppKit
@preconcurrency import Carbon
import MacPocketCore

/// Keyboard input: Carbon and local hotkey presses, the held modifiers' release, and keys while the panel is key.
extension WindowSwitcherHotkeyController {
    func installLocalMonitor() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .scrollWheel, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            let consumed: Bool = MainActor.assumeIsolated {
                guard let self else { return false }
                if self.recordingShortcut { return false }
                if Self.pointerEvents.contains(event.type) { return self.handlePointer(event) }
                // Carbon dispatch is global; input aimed at this app can arrive only as NSEvent.
                if event.type == .keyDown, let index = self.registeredShortcutIndex(for: event) {
                    self.receiveShortcut(index: index, backwards: event.modifierFlags.contains(.shift), source: "local", timestamp: event.timestamp)
                    return true
                }
                guard self.presenter.isKey, self.sessionID != nil else { return false }
                return event.type == .flagsChanged ? self.handleFlags(event) : self.handleKey(event)
            }
            return consumed ? nil : event
        }
    }

    private func registeredShortcutIndex(for event: NSEvent) -> Int? {
        guard registrar.hasRegisteredKeys else { return nil }
        let pressed = Self.switcherModifiers(event.modifierFlags)
        return shortcuts.indices.first { index in
            shortcuts[index].keyCode == event.keyCode && shortcuts[index].modifiers == pressed
                && ownsNativeKeys(for: shortcuts[index])
                && registrar.isRegistered(index: index)
        }
    }

    private func handleFlags(_ event: NSEvent) -> Bool {
        handleModifierState(event.modifierFlags)
    }

    @discardableResult func handleModifierState(_ flags: NSEvent.ModifierFlags) -> Bool {
        guard sessionID != nil, let shortcut = activeShortcut, !heldModifiers.isEmpty,
              flags.intersection(heldModifiers).isEmpty else { return false }
        guard ownsNativeKeys(for: shortcut) else { dismiss(animated: false);return true }
        heldModifiers = []
        modifierTimer?.invalidate()
        modifierTimer = nil
        switch SwitcherReleaseDecision.resolve(shortcut.releaseBehavior, isSearching: model.isSearching) {
        case .choose:
#if DEBUG
            if let id = sessionID { onModifierReleaseCommitForAudit?(id) }
#endif
            requestCommit()
        case .beginSearch:
            revealHeldPanel()
            model.beginSearch()
        case .keepOpen: revealHeldPanel()
        }
        return true
    }

    private func revealHeldPanel() {
        guard let id = sessionID, !presenter.isVisible else { return }
        showTask?.cancel()
        showTask = nil
        presentPanel(sessionID: id)
    }

    func handleKey(_ event: NSEvent) -> Bool {
        if !heldModifiers.isEmpty,let shortcut = activeShortcut,!ownsNativeKeys(for: shortcut) {
            dismiss(animated: false)
            return true
        }
        let flags = event.modifierFlags
        let command = SwitcherPanelInput.command(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers ?? "",
            modifiers: Self.switcherModifiers(flags), shift: flags.contains(.shift), held: Self.switcherModifiers(heldModifiers),
            isSearching: model.isSearching, options: activeNavigation ?? SwitcherNavigationOptions.load(sessionSettings), bindings: actionBindings)
        if let command {
            switch command {
            case .move(let backwards, let count): step(backwards: backwards, by: count)
            case .row(let backwards): stepRow(backwards: backwards)
            case .pick(let position): pick(position: position)
            case .toggleApplicationScope: changeScope { [selected = model.selected] in $0.toggleApplication(of: selected) }
            case .cycleLocationScope: changeScope { [base = model.sessionFilter ?? WindowListFilter()] in
                $0.cycleLocation(displayCount: NSScreen.screens.count, base: base)
            }
            case .ignore: break
            case .action(let action):
                switch action {
                case .choose: requestCommit()
                case .previous: step(backwards: true)
                case .cancel: cancelOrClearSearch()
                case .search: model.beginSearch()
                case .close: perform(.close)
                case .minimizeRestore: perform(model.selected?.minimized == true ? .restore : .minimize)
                case .fullScreen: perform(.toggleFullScreen)
                case .hide: perform(.hideApplication)
                case .quit: perform(.quitApplication)
                }
            }
            return true
        }
        switch Int(event.keyCode) {
        case kVK_Delete:
            if !model.sessionSearch.isEmpty { model.sessionSearch.removeLast() }
            return true
        default: break
        }
        if flags.contains(.command), !heldModifiers.contains(.command) { return true }
        guard let character = event.charactersIgnoringModifiers, !character.isEmpty,
              character.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.union(.punctuationCharacters).union(.symbols).union(.whitespaces).contains($0) })
        else { return false }
        model.beginSearch()
        model.sessionSearch += character
        return true
    }

    private func cancelOrClearSearch() {
        if !model.sessionSearch.isEmpty { model.sessionSearch = "" } else { dismiss(restorePrevious: true) }
    }

    func receiveHotkey(_ id: UInt32, source: String, timestamp: TimeInterval) {
        guard let entry = registrar.hotkey(id) else { return }
        receiveShortcut(index: entry.index, backwards: entry.backwards, source: source, timestamp: timestamp)
#if DEBUG
        if source == "carbon" { onCarbonInvocationForAudit?(id,sessionID) }
#endif
    }

    private func receiveShortcut(index: Int, backwards: Bool, source: String, timestamp: TimeInterval) {
        guard registrar.hasRegisteredKeys, shortcuts.indices.contains(index) else { return }
        guard ownsNativeKeys(for: shortcuts[index]) else { return }
        // Some delivery paths provide both Carbon and NSEvent for one physical press.
        guard invocations.accepts(id: shortcuts[index].id, backwards: backwards, source: source, timestamp: timestamp) else { return }
        summon(shortcut: shortcuts[index], backwards: backwards, holdsModifiers: true)
    }

    static func eventFlags(_ modifiers: SwitcherModifiers) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers.contains(.control) { flags.insert(.control) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.command) { flags.insert(.command) }
        return flags
    }

    private static func switcherModifiers(_ flags: NSEvent.ModifierFlags) -> SwitcherModifiers {
        [flags.contains(.control) ? .control : [], flags.contains(.option) ? .option : [], flags.contains(.command) ? .command : []]
    }
}
