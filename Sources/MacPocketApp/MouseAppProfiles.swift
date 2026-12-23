import Combine
import MacPocketCore

/// The button and scroll settings as the one list of app profiles both Fare tabs show. It stores nothing: a change goes
/// to the service whose part changed.
@MainActor final class MouseAppProfiles: ObservableObject {
    static let shared = MouseAppProfiles(buttons: .shared, scrolling: .shared)
    let buttons: MouseButtonService
    let scrolling: MouseScrollService
    private var changes: Set<AnyCancellable> = []

    init(buttons: MouseButtonService, scrolling: MouseScrollService) {
        self.buttons = buttons
        self.scrolling = scrolling
        buttons.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &changes)
        scrolling.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &changes)
    }

    /// The list with the switches of the Tuşlar tab.
    var forButtons: MouseProfileSettings {
        get { settings(.buttons) }
        set { apply(newValue) }
    }

    /// The list with the switches of the Kaydırma tab.
    var forScrolling: MouseProfileSettings {
        get { settings(.scrolling) }
        set { apply(newValue) }
    }

    private func settings(_ area: MouseProfileSettings.Area) -> MouseProfileSettings {
        MouseProfileSettings(buttons: buttons.settings, scrolling: scrolling.settings, area: area)
    }

    private func apply(_ new: MouseProfileSettings) {
        if buttons.settings != new.buttons { buttons.settings = new.buttons }
        if scrolling.settings != new.scrolling { scrolling.settings = new.scrolling }
    }
}
