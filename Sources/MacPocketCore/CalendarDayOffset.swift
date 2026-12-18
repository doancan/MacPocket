import Foundation

/// How far apart two time zones' calendar dates are at one instant.
public enum CalendarDayOffset {
    /// Days `zone`'s date is ahead of `reference`'s at `date`: 1 when it is already tomorrow there, −1 when it is
    /// still yesterday, 0 on the same date.
    public static func days(at date: Date, in zone: TimeZone, relativeTo reference: TimeZone) -> Int {
        // Each zone's year, month and day, counted in one fixed calendar: subtracting the two zones' own midnights
        // would compare instants hours apart and truncate a real day change to 0.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        func day(in zone: TimeZone) -> Date? {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            return utc.date(from: calendar.dateComponents([.year, .month, .day], from: date))
        }
        guard let there = day(in: zone), let here = day(in: reference) else { return 0 }
        return utc.dateComponents([.day], from: here, to: there).day ?? 0
    }
}
