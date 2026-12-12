import MacPocketCore
import SwiftUI

/// The reads a popover page makes on its own while it is on screen, beside the shared system sample. Live by
/// default; render tests substitute fixed values so no test touches the hardware or the network.
struct MenuBarDetailReaders: Sendable {
    /// Battery wear; changes over weeks, so the Power page reads it once each time it opens.
    var batteryHealth: @Sendable () -> BatteryHealthSummary? = { PowerInspector.overview().batteryHealth }
}

extension EnvironmentValues {
    @Entry var menuBarDetailReaders = MenuBarDetailReaders()
}
