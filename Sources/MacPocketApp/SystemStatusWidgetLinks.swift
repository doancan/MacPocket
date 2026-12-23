import Foundation
import MacPocketShared

extension SystemStatusLink.Destination {
    /// The page that shows more about what was tapped.
    var page: PocketPageIntentValue {
        switch self {
        case .overview: .overview
        case .reading(let reading):
            switch reading {
            case .processor, .memory, .uptime: .performance
            case .disk: .diskManager
            case .battery, .temperature, .fan, .keepAwake: .power
            case .network: .network
            }
        }
    }
}
