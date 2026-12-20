import MacPocketCore
import MacPocketUI
import SwiftUI

/// The action menu shared by mouse buttons and trackpad taps, grouped as `MouseButtonAction.menuSections`.
/// nil stands for "use the general binding" and is offered only when `inheritTitle` is given.
struct InputActionPicker: View {
    let label: Text
    @Binding var selection: MouseButtonAction?
    var inheritTitle: LocalizedStringKey?

    var body: some View {
        Picker(selection: $selection) {
            if let inheritTitle { Text(inheritTitle).tag(nil as MouseButtonAction?) }
            ForEach(sections) { section in
                if let title = section.title {
                    Section(title) { rows(section.actions) }
                } else {
                    rows(section.actions)
                }
            }
        } label: { label }
        .labelsHidden()
        .frame(maxWidth: 280, alignment: .leading)
        .pocketMenuPicker()
    }

    /// Uygulamalar is listed only where the system has it, unless it is already chosen: a picker must always be
    /// able to show its selection.
    private var sections: [MouseButtonAction.MenuSection] {
        MouseButtonAction.menuSections(applicationsAvailable: SystemInputActions.applicationsAvailable || selection == .applications)
    }

    private func rows(_ actions: [MouseButtonAction]) -> some View {
        ForEach(actions) { action in Text(action.localizedTitle).tag(Optional(action)) }
    }
}
