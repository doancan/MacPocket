import Darwin

/// Who gets the focus back when a panel MacPocket brought forward during a capture closes: the app the person was
/// in when the capture started, and MacPocket hidden again if it was hidden (bringing it forward unhid it).
struct ScreenshotFocusReturn: Equatable {
    let previousApp: pid_t?
    let wasHidden: Bool
    let ownApp: pid_t
    /// Whether MacPocket is still the app in front when the focus is given back. Once the person went to another app
    /// by themselves, taking the focus back to the app they left would pull them away from where they are.
    var ownAppIsActive = true

    /// The app to activate again; nil when the person was in MacPocket itself, no app was in front, or they have
    /// already left MacPocket.
    var appToActivate: pid_t? { previousApp == ownApp || !ownAppIsActive ? nil : previousApp }
    var hidesAgain: Bool { wasHidden }
}
