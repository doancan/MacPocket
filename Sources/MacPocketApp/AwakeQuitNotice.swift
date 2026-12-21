import Foundation
import MacPocketCore
import MacPocketUI

/// The sentence the quit confirmation shows while Keep Awake runs. With "Resume after restart" on, a manual
/// session is started again at the next launch, so it must not claim the session simply ends.
enum AwakeQuitNotice {
    static func message(session: AwakeSession, isAutomatic: Bool, resumeEnabled: Bool, now: Date = Date()) -> String {
        guard resumeEnabled, !isAutomatic else {
            return String(localized: "MacPocket’tan çıkarsan uyanık tutma sona erer ve Mac yeniden normal şekilde uyuyabilir.")
        }
        guard let end = session.endsAt else {
            return String(localized: "MacPocket’tan çıkarsan uyanık tutma durur; sonraki açılışta süresiz olarak yeniden başlar.")
        }
        let remaining = end.timeIntervalSince(now)
        guard remaining >= AwakeResume.minimumRemainingSeconds else {
            return String(localized: "MacPocket’tan çıkarsan uyanık tutma sona erer ve Mac yeniden normal şekilde uyuyabilir.")
        }
        return String(localized: "MacPocket’tan çıkarsan uyanık tutma durur; sonraki açılışta kalan \(pocketDuration(remaining)) ile devam eder.")
    }
}
