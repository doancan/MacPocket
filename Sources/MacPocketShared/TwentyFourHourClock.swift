import Foundation

public extension Locale {
    /// The same language and region with the 24-hour clock: MacPocket writes 17:05 whatever this Mac's 12/24-hour
    /// setting is. Only the menu bar clock follows that setting.
    var withTwentyFourHourClock: Locale {
        var components = Locale.Components(locale: self)
        components.hourCycle = .zeroToTwentyThree
        return Locale(components: components)
    }
}
