import Foundation
import MacPocketCore
import MacPocketProcesses
import UserNotifications

/// The app's one `UNUserNotificationCenterDelegate`: a notification center has a single delegate, so every
/// notification with actions goes through here. Notifications it does not own keep the behavior they had without a
/// delegate (no banner while MacPocket is in front, a click only opens MacPocket).
final class PocketNotificationCenter: NSObject, UNUserNotificationCenterDelegate, Sendable {
    static let shared = PocketNotificationCenter()

    static let forgottenFindingCategory = "MacPocket.forgotten.finding"
    static let forgottenFindingWithoutStopCategory = "MacPocket.forgotten.findingWithoutStop"
    static let forgottenGraceCategory = "MacPocket.forgotten.grace"
    static let forgottenStoppedCategory = "MacPocket.forgotten.stopped"

    private static let forgottenCategories: Set<String> = [forgottenFindingCategory, forgottenFindingWithoutStopCategory,
                                                           forgottenGraceCategory, forgottenStoppedCategory]

    /// Sets the delegate and the categories. Only in a packaged app: UserNotifications needs a bundle.
    @MainActor
    func install() {
        guard PocketAlertNotifier.isAvailable else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let stop = UNNotificationAction(identifier: ForgottenNotificationAction.stop.rawValue, title: String(localized: "Durdur"),
                                        options: [.destructive])
        let keep = UNNotificationAction(identifier: ForgottenNotificationAction.keepRunning.rawValue,
                                        title: String(localized: "Çalışmaya devam etsin"))
        let pause = UNNotificationAction(identifier: ForgottenNotificationAction.pauseOneHour.rawValue,
                                         title: String(localized: "1 saat duraklat"))
        let exempt = UNNotificationAction(identifier: ForgottenNotificationAction.exempt.rawValue,
                                          title: String(localized: "Hep yok say"))
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.forgottenFindingCategory, actions: [stop, keep, pause, exempt], intentIdentifiers: []),
            UNNotificationCategory(identifier: Self.forgottenFindingWithoutStopCategory, actions: [keep, pause, exempt],
                                   intentIdentifiers: []),
            UNNotificationCategory(identifier: Self.forgottenGraceCategory, actions: [keep], intentIdentifiers: []),
            UNNotificationCategory(identifier: Self.forgottenStoppedCategory, actions: [], intentIdentifiers: []),
        ])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        // MacPocket lives in the menu bar and is "in front" while its panel is open: a guard notice still shows.
        Self.forgottenCategories.contains(notification.request.content.categoryIdentifier) ? [.banner, .list, .sound] : []
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let content = response.notification.request.content
        // A notice left from before the module was switched off does nothing; acting on it would start the guard.
        guard Self.forgottenCategories.contains(content.categoryIdentifier), PocketModule.forgottenProcesses.isAvailable() else { return }
        let identifier = response.notification.request.identifier
        if let action = ForgottenNotificationAction(rawValue: response.actionIdentifier) {
            await ForgottenGuardService.shared.handleNotificationAction(action, identifier: identifier)
        } else if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            await ForgottenGuardService.shared.showInApp()
        }
    }
}

/// The guard's notifications. Asks once, provisionally (quiet delivery, no prompt), the first time there is
/// something to say; Settings can ask for full permission. Without permission the guard works the same, in the app.
@MainActor
final class ForgottenUserNotifier: ForgottenNotifying {
    private var authorizationAsked = false

    func post(_ notice: ForgottenNotificationContent) {
        guard PocketAlertNotifier.isAvailable else { return }
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.body = notice.body
        content.threadIdentifier = "MacPocket.forgotten"
        switch notice.kind {
        case .finding:
            content.categoryIdentifier = notice.canStop ? PocketNotificationCenter.forgottenFindingCategory
                : PocketNotificationCenter.forgottenFindingWithoutStopCategory
            content.sound = .default
        case .grace:
            content.categoryIdentifier = PocketNotificationCenter.forgottenGraceCategory
            content.sound = .default
            content.interruptionLevel = .timeSensitive
        case .stopped:
            content.categoryIdentifier = PocketNotificationCenter.forgottenStoppedCategory
        }
        let request = UNNotificationRequest(identifier: notice.identifier, content: content, trigger: nil)
        let askFirst = !authorizationAsked
        authorizationAsked = true
        Task {
            let center = UNUserNotificationCenter.current()
            if askFirst, await center.notificationSettings().authorizationStatus == .notDetermined {
                _ = try? await center.requestAuthorization(options: [.alert, .sound, .provisional])
            }
            let status = await center.notificationSettings().authorizationStatus
            guard status == .authorized || status == .provisional else { return }
            try? await center.add(request)
        }
    }

    func withdraw(identifier: String) {
        guard PocketAlertNotifier.isAvailable else { return }
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
    }
}
