import Foundation
import MacPocketCore

package func pocketPercent(_ value: Double, decimals: Bool = false) -> String {
    MenuBarFormatter.percentValue(value, fractionDigits: decimals ? 1 : 0)
}

/// A process's per-core CPU sample in the scale chosen in Settings → Monitoring.
package func pocketProcessCPU(_ perCorePercent: Double, scale: ProcessCPUScale = .load(from: .standard)) -> String {
    pocketPercent(scale.value(perCorePercent, logicalCPUCount: ProcessInfo.processInfo.activeProcessorCount), decimals: true)
}
