import MacPocketWidgetUI
import SwiftUI
import WidgetKit

@main
struct MacPocketWidgets: WidgetBundle {
    var body: some Widget {
        SystemDataWidget()
        SystemStatusWidget()
    }
}
