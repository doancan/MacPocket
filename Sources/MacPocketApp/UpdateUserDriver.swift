import AppKit
import MacPocketCore
import Sparkle

/// MacPocket draws the update UI itself (the cue, the menu, Settings), so `UpdateService` is Sparkle's user
/// driver: each callback becomes an `UpdateEvent`, and the person's choices become Sparkle's replies. Sparkle
/// calls these on the main thread.
///
/// `showUpdateInFocus` is left out on purpose: with it, Sparkle reports that a check can start while a found
/// update is still being answered, and a check started then only brings that update forward instead of reading
/// the feed.
///
/// Replies keep Sparkle from holding anything back: a scheduled find is dismissed at once (nothing is downloaded
/// or kept to resume), so the next check always reads the feed again and finds the newest release.
extension UpdateService: @MainActor SPUUserDriver {
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        // Info.plist turns automatic checks on, so Sparkle should never ask; if it does, keep checks on and
        // send nothing about the Mac.
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        send(.checkStarted)
    }

    func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        let version = appcastItem.displayVersionString
        guard !appcastItem.isInformationOnlyUpdate else {
            // Not installable from the app; never published for MacPocket.
            reply(.dismiss)
            return
        }
        // `request` is kept until the session ends, so a failed download of an update the person asked for is
        // reported.
        send(.found(version: version))
        switch request {
        case .install?:
            reply(.install)
        case .check?:
            Task { @MainActor in
                reply(UpdateAlerts.offer(version: version) ? .install : .dismiss)
            }
        case nil:
            // A scheduled find: the cue shows it; Update checks again and installs the newest.
            reply(.dismiss)
        }
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}

    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}

    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        let asked = request != nil
        request = nil
        send(.checked)
        guard asked else { return acknowledgement() }
        Task { @MainActor in
            UpdateAlerts.upToDate(installedVersion: Self.installedVersion)
            acknowledgement()
        }
    }

    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        let asked = request != nil
        request = nil
        Self.logger.error("Update failed: \(error.localizedDescription, privacy: .public)")
        // The problem itself arrives through the delegate (abort, end of cycle) and shows in Settings.
        guard asked else { return acknowledgement() }
        Task { @MainActor in
            UpdateAlerts.failed(UpdateProblem(error: error, version: status.phase.version))
            acknowledgement()
        }
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        expectedDownloadLength = 0
        receivedDownloadLength = 0
        send(.downloadStarted)
    }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
        expectedDownloadLength = expectedContentLength
        receivedDownloadLength = 0
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        receivedDownloadLength += length
        guard expectedDownloadLength > 0 else { return }
        let fraction = Double(receivedDownloadLength) / Double(expectedDownloadLength)
        // Whole percents: Sparkle reports every network chunk, the cue needs no more than a hundred redraws.
        let rounded = (fraction * 100).rounded(.down) / 100
        if case .downloading(_, let shown) = status.phase, shown == rounded { return }
        send(.downloadProgress(rounded))
    }

    func showDownloadDidStartExtractingUpdate() {
        send(.preparing)
    }

    func showExtractionReceivedProgress(_ progress: Double) {}

    /// Restarts at once, since the person asked for the update, unless something must not be cut short: then
    /// the cue waits with Restart until it ends.
    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        send(.readyToInstall)
        guard PocketActivity.blocker == nil else {
            pendingRestart = reply
            return
        }
        beginRestart()
        reply(.install)
    }

    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
        // Kept for a refused quit: Restart asks Sparkle to quit MacPocket again.
        retryTermination = retryTerminatingApplication
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        acknowledgement()
    }

    func dismissUpdateInstallation() {
        request = nil
        pendingRestart = nil
        retryTermination = nil
        sessionEnded()
    }
}

/// The few messages an update check the person started answers with.
@MainActor
enum UpdateAlerts {
    /// Check for Updates found a release; true to install it now.
    static func offer(version: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "MacPocket \(version) var")
        alert.informativeText = String(localized: "Güncelle’ye basınca indirilir, imzası doğrulanır ve MacPocket yeni sürümle yeniden açılır. Yenilikler açılışta gösterilir.")
        alert.addButton(withTitle: String(localized: "Güncelle"))
        alert.addButton(withTitle: String(localized: "Sonra"))
        alert.addButton(withTitle: String(localized: "Bu Sürümde Neler Var"))
        NSApp.activate(ignoringOtherApps: true)
        // The third button opens the site and asks again, so the choice stays Update or Later.
        while true {
            switch alert.runModal() {
            case .alertFirstButtonReturn: return true
            case .alertThirdButtonReturn: NSWorkspace.shared.open(PocketLinks.changelog(version: version))
            default: return false
            }
        }
    }

    static func upToDate(installedVersion: String) {
        let alert = NSAlert()
        alert.messageText = String(localized: "MacPocket güncel")
        alert.informativeText = String(localized: "\(installedVersion) en yeni sürüm.")
        alert.addButton(withTitle: String(localized: "Tamam"))
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    static func failed(_ problem: UpdateProblem?) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "MacPocket güncellenemedi")
        alert.informativeText = switch problem {
        case .offline?: String(localized: "İnternet bağlantısı yok. Bağlantı gelince yeniden dene.")
        case .downloadFailed?: String(localized: "Güncelleme indirilemedi. Biraz sonra yeniden dene.")
        case .notVerified?: String(localized: "İndirilen güncellemenin imzası doğrulanamadı; kurulmadı.")
        case .installFailed?: String(localized: "Güncelleme kurulamadı. Biraz sonra yeniden dene.")
        case .checkFailed?, nil: String(localized: "Sürüm listesi okunamadı. Biraz sonra yeniden dene.")
        }
        alert.addButton(withTitle: String(localized: "Tamam"))
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
