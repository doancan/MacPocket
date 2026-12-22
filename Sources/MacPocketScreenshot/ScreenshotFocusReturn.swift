import Darwin

/// Who gets the focus back when a panel MacPocket brought forward during a capture closes: the app the person was
/// in when the capture started, and MacPocket hidden again if it was hidden (bringing it forward unhid it).
struct ScreenshotFocusReturn: Equatable {
    let previousApp: pid_t?
    let wasHidden: Bool
    let ownApp: pid_t

    /// The app to activate again; nil when the person was in MacPocket itself or no app was in front.
    var appToActivate: pid_t? { previousApp == ownApp ? nil : previousApp }
    var hidesAgain: Bool { wasHidden }
}
