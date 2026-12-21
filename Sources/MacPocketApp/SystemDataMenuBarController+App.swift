extension SystemDataMenuBarController {
    /// The app's Sistem Verisi menu bar item: a click opens the page in the main window.
    static let shared = SystemDataMenuBarController(openTool: {
        SystemDataRouting.open(tab: nil, in: PocketApplicationState.shared.model)
    })
}
