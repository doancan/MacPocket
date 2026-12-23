import AppKit
import Combine
import MacPocketHomebrew
import MacPocketShared
import MacPocketProcesses
import MacPocketWindowSwitcher
import MacPocketAIUsage
import MacPocketCore
import MacPocketScreenshot
import MacPocketSSH

@MainActor
final class PocketAppDelegate: NSObject, NSApplicationDelegate {
    private var defaultsObserver: AnyCancellable?
    private var switcherCommandListener: SwitcherCLIListener?
    private let archiveService = ArchiveServiceProvider { ArchiveExtractionService.shared.extract($0) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if ProductExpansionRuntimeAudit.nativeRequested { ProductExpansionRuntimeAudit.launchNative(); return }
        if CableImpactRuntimeAudit.requested { CableImpactRuntimeAudit.launch(); return }
        if UninstallRuntimeAudit.requested { UninstallRuntimeAudit.launch(); return }
        if WeatherBasketRuntimeAudit.requested { WeatherBasketRuntimeAudit.launch(); return }
        if StatusPopoverRuntimeAudit.requested { StatusPopoverRuntimeAudit.launch(); return }
        if SystemDataRuntimeAudit.requested { SystemDataRuntimeAudit.launch(); return }
        #endif
        if PocketLaunch.isBackgroundLaunch(NSAppleEventManager.shared().currentAppleEvent) {
            PocketLaunch.startedInBackground = true
            PocketLaunch.observeMenuCommands()
        }
        archiveService.register()
        _ = PocketRelaunch.languageAtLaunch
        // Decided now, against this launch's state (setup wizard pending, relaunch marker), not whenever a view
        // first reads it.
        _ = WhatsNewModel.shared
        RetiredPreferences.remove()
        FocusRelease.install()
        LaunchDestination.migrateMergedPages()
        PocketNotificationCenter.shared.install()
        DeveloperStorageService.shared.start()
        FanControlService.resumeSavedProfile()
        LongCommandNotifier.shared.start()
        // Profile lists mark the profile that acts in the app used last; MacPocket is frontmost while they show.
        LastUsedApplication.shared.start()
        PocketDock.apply()
        let commandService = SwitcherCommandService(controller: .shared)
        switcherCommandListener = try? SwitcherCLIListener(portName: SwitcherCLITransport.portName(bundleIdentifier: Bundle.main.bundleIdentifier ?? "com.doancan.MacPocket")) { request in
            await commandService.execute(request)
        }
        // The Dock icon must come back if the menu bar item is hidden from anywhere (Settings, menu, import).
        defaultsObserver = DefaultsKeyObserver.shared.observe([PocketPreferenceKey.showInDock, MenuBarPreferences.visibleKey]) {
            PocketDock.apply()
        }
        if PocketLaunch.showsWindow, !PocketLaunch.startedInBackground { NSApp.activate(ignoringOtherApps: true) }
        #if DEBUG
        // Exercise the ordinary scan from the signed app, whose identifier the root helper requires.
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--audit-switcher"), arguments.indices.contains(index + 1) {
            Task { @MainActor in await WindowSwitcherRuntimeAudit.run(destination: URL(fileURLWithPath: arguments[index + 1])) }
        }
        if let index = arguments.firstIndex(of: "--audit-awake-live"), arguments.indices.contains(index + 1) {
            let destination = URL(fileURLWithPath: arguments[index + 1])
            Task { @MainActor in await AwakeLiveRuntimeAudit.run(destination: destination); NSApp.terminate(nil) }
        }
        if let index = arguments.firstIndex(of: "--audit-ai-usage"), arguments.indices.contains(index + 1) {
            Task { @MainActor in await AIUsageRuntimeAudit.run(destination: URL(fileURLWithPath: arguments[index + 1])) }
        }
        if let index = arguments.firstIndex(of: "--audit-modules"), arguments.indices.contains(index + 1) {
            Task { @MainActor in await ModuleRuntimeAudit.run(destination: URL(fileURLWithPath: arguments[index + 1])) }
        }
        if let index = arguments.firstIndex(of: "--audit-ssh"), arguments.indices.contains(index + 1) {
            let destination = URL(fileURLWithPath: arguments[index + 1])
            Task { @MainActor in await SSHRuntimeAudit.run(destination: destination) }
        }
        if let index = arguments.firstIndex(of: "--audit-network"), arguments.indices.contains(index + 1) {
            let destination = URL(fileURLWithPath: arguments[index + 1])
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                await NetworkRuntimeAudit.run(destination: destination)
            }
        }
        // Opens one catalog tool at launch, so every page can be captured without driving the UI.
        if let index = arguments.firstIndex(of: "--open-tool"), arguments.indices.contains(index + 1) {
            PocketApplicationState.shared.model.openCatalogTool(arguments[index + 1])
        }
        if arguments.contains("--open-practical") { PocketApplicationState.shared.model.navigation.open(.practical) }
        if arguments.contains("--open-case-converter") {
            PracticalWorkspace.shared.selected = .caseConverter
            PocketApplicationState.shared.model.navigation.open(.practical)
        }
        // Launch options that open every page or snapshot the window must not ping on their own.
        if ["--audit-tools", "--audit-practical", "--snapshot-main-window", "--open-tool"].contains(where: arguments.contains) {
            ConnectionDiagnosisModel.shared.automaticRunsEnabled = false
        }
        if let index = arguments.firstIndex(of: "--audit-practical"), arguments.indices.contains(index + 1) {
            let destination = URL(fileURLWithPath: arguments[index + 1])
            Task { @MainActor in await ToolUIAudit.runPractical(destination: destination) }
        }
        if let index = arguments.firstIndex(of: "--audit-tools"), arguments.indices.contains(index + 1) {
            let destination = URL(fileURLWithPath: arguments[index + 1])
            Task { @MainActor in await ToolUIAudit.run(destination: destination) }
        }
        if arguments.contains("--open-usb-eject") {
            PocketApplicationState.shared.model.navigation.open(DiskManagerTab.overview)
        }
        if let index = arguments.firstIndex(of: "--snapshot-main-window"), arguments.indices.contains(index + 1) {
            let destination = URL(fileURLWithPath: arguments[index + 1])
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                // Render only our own view hierarchy; this does not capture the screen or other applications.
                guard let window = NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }), let view = window.contentView,
                      let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try? bitmap.representation(using: .png, properties: [:])?.write(to: destination, options: .atomic)
            }
        }
        if let index = arguments.firstIndex(of: "--diagnose-weather"), arguments.indices.contains(index + 2) {
            let query = arguments[index + 1]
            let destination = URL(fileURLWithPath: arguments[index + 2])
            Task { @MainActor in
                var report: [String: Any] = [:]
                do {
                    let places = try await WeatherLocationSearch.find(query)
                    report["places"] = places.map { ["name": $0.name, "latitude": $0.latitude,
                                                    "longitude": $0.longitude, "timeZone": $0.timeZone] as [String: Any] }
                    if let place = places.first {
                        let result = try await WeatherProviderClient.fetch(source: .openMeteo, location: place, language: "tr")
                        report["temperature"] = result.current.temperature
                        report["hourlyCount"] = result.hourly.count
                        report["forecastCount"] = result.forecast.count
                        report["symbol"] = result.symbol
                        report["timeZone"] = result.timeZone.identifier
                        let settings = MenuBarModuleSettings.defaults(for: .weather)
                        report["menuBarText"] = MenuBarFormatter.reading(.weather, settings: settings, snapshot: nil, weather: result).lines
                    }
                } catch { report["error"] = error.localizedDescription }
                report["ui"] = PocketApplicationState.shared.statusItem.showWeatherForDiagnostics()
                if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                    try? data.write(to: destination, options: .atomic)
                }
            }
        }
        if let index = arguments.firstIndex(of: "--diagnose-lan"), arguments.indices.contains(index + 1) {
            let destination = URL(fileURLWithPath: arguments[index + 1])
            Task { @MainActor in
                if arguments.contains("--restore-wizard-helper") {
                    try? await FanControlService.shared.restoreWizardRegistration()
                }
                PocketApplicationState.shared.model.navigation.open(NetworkTab.localNetwork)
                let model = LANScannerModel.shared
                await model.scan()
                while model.scanning { try? await Task.sleep(for: .milliseconds(100)) }
                let report: [String: Any] = [
                    "error": model.error ?? "",
                    "helper": String(describing: FanControlService.shared.availability),
                    "networks": model.results.map { result in [
                        "cidr": result.network.subnet.description,
                        "devices": result.devices.map { ["ip": $0.ip, "mac": $0.mac ?? "", "source": $0.macSource.rawValue] }
                    ] as [String: Any] },
                ]
                if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                    try? data.write(to: destination, options: .atomic)
                }
            }
        }
        #endif
    }

    /// Archives opened in Finder (MacPocket claims no other document type) and taps on the Mac Status widget.
    func application(_ application: NSApplication, open urls: [URL]) {
        let archives = urls.filter(\.isFileURL)
        if !archives.isEmpty { ArchiveExtractionService.shared.extract(archives) }
        guard let destination = urls.lazy.compactMap({ SystemStatusLink.destination(of: $0) }).first else { return }
        // A tap that also started MacPocket: its window stays, whatever the launch settings say.
        PocketLaunch.windowRequested = true
        destination.page.show(in: PocketApplicationState.shared.model)
    }

    /// Dock icon click with no window open (for example after "show window at launch" was turned off).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        PocketLaunch.windowRequested = true
        guard PocketLaunch.reopenShowsMainWindow(sender.windows), let open = PocketApplicationState.shared.model.openMainWindow else { return true }
        open()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Read now: the Apple event is only current while this call runs.
        let request = QuitRequest(quitReason: Self.currentQuitReason())
        switch TerminationBlockers.plan(running: PocketActivity.running, request: request) {
        case .proceed:
            return remainingQuitChecks(sender, request: request)
        case .ask(let blocker):
            return askToQuit(during: blocker, sender)
        case .finishThenQuit(let stopping, let limit):
            // A logout, restart or shutdown is never refused: nobody may be at the screen to answer an alert.
            stopForSystemQuit(stopping)
            replyLater(waitingAtMost: limit, until: { PocketActivity.running.isEmpty }) { [self] in
                remainingQuitChecks(sender, request: .system)
            }
            return .terminateLater
        }
    }

    /// The reason a logout, restart or shutdown puts in the quit Apple event; nil for ⌘Q and the menu.
    private static func currentQuitReason() -> FourCharCode? {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventClass == kCoreEventClass, event.eventID == kAEQuitApplication else { return nil }
        guard let reason = event.attributeDescriptor(forKeyword: kAEQuitReason)
                ?? event.paramDescriptor(forKeyword: kAEQuitReason) else { return nil }
        return reason.descriptorType == typeType ? reason.typeCodeValue : reason.enumCodeValue
    }

    private func askToQuit(during blocker: BusyActivity, _ sender: NSApplication) -> NSApplication.TerminateReply {
        switch blocker {
        case .benchmark, .archiveExtraction:
            let alert = NSAlert()
            alert.messageText = blocker.quitAlert.title
            alert.informativeText = blocker.quitAlert.message
            alert.addButton(withTitle: String(localized: "Durdur ve Çık"))
            alert.addButton(withTitle: String(localized: "Vazgeç"))
            guard alert.runModal() == .alertFirstButtonReturn else { return cancelTermination() }
            if blocker == .benchmark { BenchmarkModel.shared.stopAll() } else { ArchiveExtractionService.shared.stop() }
            // The disk test removes its file on the way out, as an extraction does; CoreMark can't be interrupted and may still run when
            // the wait ends, which only costs its result.
            replyLater(waitingAtMost: TerminationBlockers.systemQuitWait,
                       until: { !PocketActivity.running.contains(blocker) }) { [self] in
                // Another operation may have been running beside the test: it is asked about as on any quit.
                if let next = TerminationBlockers.first(of: PocketActivity.running.subtracting([blocker])) {
                    return askToQuit(during: next, sender)
                }
                return remainingQuitChecks(sender, request: .person)
            }
            return .terminateLater
        case .screenRecording:
            // Quitting must stay possible while recording; it just shouldn't happen by surprise.
            let alert = NSAlert()
            alert.messageText = BusyActivity.screenRecording.quitAlert.title
            alert.informativeText = BusyActivity.screenRecording.quitAlert.message
            alert.addButton(withTitle: String(localized: "Vazgeç"))
            alert.addButton(withTitle: String(localized: "Bitir ve Çık"))
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertSecondButtonReturn else { return cancelTermination() }
            // Finish what can be kept, as on a logout: the recorded file gets closed, and a GIF being made is
            // stopped with its video kept, instead of leaving a half-written file and a video in the temporary folder.
            stopForSystemQuit([.screenRecording])
            replyLater(waitingAtMost: TerminationBlockers.systemQuitWait,
                       until: { !PocketActivity.running.contains(.screenRecording) }) { [self] in
                remainingQuitChecks(sender, request: .person)
            }
            return .terminateLater
        case .uninstall, .homebrew, .diskCleanup, .developerStorageMove:
            let alert = NSAlert()
            alert.messageText = blocker.quitAlert.title
            alert.informativeText = blocker.quitAlert.message
            alert.addButton(withTitle: String(localized: "Bekle"))
            alert.runModal()
            return cancelTermination()
        }
    }

    /// Stops what a logout can interrupt without asking. Recordings are finished so their files are kept.
    private func stopForSystemQuit(_ activities: Set<BusyActivity>) {
        if activities.contains(.benchmark) { BenchmarkModel.shared.stopAll() }
        if activities.contains(.archiveExtraction) { ArchiveExtractionService.shared.stop() }
        guard activities.contains(.screenRecording) else { return }
        if PocketModuleRuntime.shared.isRunning(.recorder) {
            Task { await ScreenRecorderService.shared.finishForQuit() }
        }
        for udid in SimulatorRecordings.shared.active.keys {
            Task { _ = await SimulatorRecordings.shared.stop(udid) }
        }
    }

    /// Waits until `isDone` or the limit, then answers the pending quit with what `decide` returns.
    private func replyLater(waitingAtMost limit: Duration, until isDone: @escaping @MainActor () -> Bool,
                            then decide: @escaping @MainActor () -> NSApplication.TerminateReply) {
        Task { @MainActor in
            _ = await TerminationBlockers.wait(atMost: limit, until: isDone)
            switch decide() {
            case .terminateNow: NSApp.reply(toApplicationShouldTerminate: true)
            case .terminateCancel: NSApp.reply(toApplicationShouldTerminate: false)
            // SSH answers itself once it has saved.
            case .terminateLater: break
            @unknown default: NSApp.reply(toApplicationShouldTerminate: false)
            }
        }
    }

    /// The checks after operations: keep-awake, unsaved screenshot edits and unsaved SSH changes. A logout doesn't ask
    /// about keep-awake, which ends with the session anyway, or about the edits: nobody may be there to answer.
    private func remainingQuitChecks(_ sender: NSApplication, request: QuitRequest) -> NSApplication.TerminateReply {
        let defaults = UserDefaults.standard
        if request == .person, PocketApplicationState.shared.model.awakeSession?.active == true, !UpdateService.restartingFromCue,
           defaults.object(forKey: PocketPreferenceKey.confirmQuitWhileAwake) as? Bool ?? true {
            let alert = NSAlert()
            alert.messageText = String(localized: "Mac’i uyanık tutma etkin")
            if let session = PocketApplicationState.shared.model.awakeSession {
                alert.informativeText = AwakeQuitNotice.message(
                    session: session, isAutomatic: PocketApplicationState.shared.model.awakeIsAutomatic,
                    resumeEnabled: AwakeResume.isEnabled(in: defaults))
            }
            alert.addButton(withTitle: String(localized: "Çık"))
            alert.addButton(withTitle: String(localized: "Vazgeç"))
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = String(localized: "Bir daha sorma")
            NSApp.activate(ignoringOtherApps: true)
            let response = alert.runModal()
            if alert.suppressionButton?.state == .on { defaults.set(false, forKey: PocketPreferenceKey.confirmQuitWhileAwake) }
            if response != .alertFirstButtonReturn { return cancelTermination() }
        }
        guard ScreenshotEditor.allowsQuit(request) else { return cancelTermination() }
        // SSH is asked only while its module runs: asking would otherwise load it just to quit.
        let sshReply = PocketModuleRuntime.shared.isRunning(.ssh)
            ? SSHRuntime.shared.prepareToTerminate(sender) { PocketLaunch.terminating = true } : .terminateNow
        if sshReply == .terminateCancel { return cancelTermination() }
        guard sshReply == .terminateNow else { return sshReply }
        PocketLaunch.terminating = true
        return .terminateNow
    }

    /// Every refusal goes through here, so an update restart waiting on this quit is offered again.
    private func cancelTermination() -> NSApplication.TerminateReply {
        NotificationCenter.default.post(name: .pocketTerminationCancelled, object: nil)
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        PocketApplicationState.shared.model.systemStatus?.stop()
        // A recording simctl is told to finish its file; left running, it would keep writing after MacPocket is gone.
        SimulatorRecordings.shared.stopAllNow()
        // A running brew gets SIGINT now; left running, it would go on changing Homebrew after MacPocket is gone.
        HomebrewModel.shared.stopForQuit()
        HomebrewAutoUpdater.shared.stop()
        switcherCommandListener?.stop()
        switcherCommandListener = nil
        PocketModuleRuntime.shared.shutdown()
        PocketRelaunch.spawnIfPending()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
