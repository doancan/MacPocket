import Foundation
import MacPocketShared
import WidgetKit

extension SystemDataSummary {
    /// Saves the numbers and, when the widget's copy is written, asks the widget to redraw from it now rather than
    /// at its next scheduled refresh. Without a file (tests, audits) the widget is neither written nor reloaded.
    func publish(to defaults: UserDefaults, file: URL?,
                 reloadWidget: (String) -> Void = { WidgetCenter.shared.reloadTimelines(ofKind: $0) }) {
        save(to: defaults, file: file)
        guard file != nil else { return }
        reloadWidget(Self.widgetKind)
    }
}
