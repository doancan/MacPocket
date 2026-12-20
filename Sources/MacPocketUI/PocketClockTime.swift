import Foundation

/// A clock time as 24-hour "HH:mm" with a two-digit hour, whatever the system 12/24-hour setting is.
package func pocketClockTime(_ date: Date, calendar: Calendar = .current, timeZone: TimeZone = .current) -> String {
    date.formatted(.verbatim("\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
                             locale: Locale(identifier: "en_US_POSIX"), timeZone: timeZone, calendar: calendar))
}
