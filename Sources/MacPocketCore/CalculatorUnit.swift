import Foundation

/// The units the Command Bar converts between, read from a fixed alias table so a word is never guessed into a unit.
/// Data sizes: `KB`…`TB` are 1000-based and `KiB`…`TiB` 1024-based; bits are written `bit`, `kbit`…`Tbit` or with
/// an upper-case prefix and a lower-case `b` (`Mb`), while `mb` in lower case is read as megabytes.
enum CalculatorUnit: CaseIterable, Sendable {
    enum Family: Sendable { case length, mass, temperature, dataSize, duration }

    case millimeters, centimeters, meters, kilometers, inches, feet, yards, miles, nauticalMiles
    case milligrams, grams, kilograms, metricTons, ounces, pounds, stones
    case celsius, fahrenheit, kelvin
    case bits, kilobits, megabits, gigabits, terabits
    case bytes, kilobytes, megabytes, gigabytes, terabytes, kibibytes, mebibytes, gibibytes, tebibytes
    case milliseconds, seconds, minutes, hours, days, weeks

    /// Aliases matched exactly, before the case-insensitive table: `B` and the bit forms that differ from bytes only
    /// in case.
    private static let exactAliases: [String: CalculatorUnit] = [
        "B": .bytes, "Kb": .kilobits, "Mb": .megabits, "Gb": .gigabits, "Tb": .terabits
    ]

    /// Lower-case aliases, in English and Turkish.
    private static let aliases: [String: CalculatorUnit] = {
        let table: [CalculatorUnit: [String]] = [
            .millimeters: ["mm", "millimeter", "millimeters", "milimetre"],
            .centimeters: ["cm", "centimeter", "centimeters", "santimetre", "santim"],
            .meters: ["m", "meter", "meters", "metre"],
            .kilometers: ["km", "kilometer", "kilometers", "kilometre"],
            .inches: ["in", "inch", "inches", "inç"],
            .feet: ["ft", "foot", "feet"],
            .yards: ["yd", "yard", "yards"],
            .miles: ["mi", "mile", "miles", "mil"],
            .nauticalMiles: ["nmi"],
            .milligrams: ["mg", "milligram", "milligrams", "miligram"],
            .grams: ["g", "gr", "gram", "grams"],
            .kilograms: ["kg", "kilogram", "kilograms", "kilo"],
            .metricTons: ["t", "ton", "tonne", "tonnes"],
            .ounces: ["oz", "ounce", "ounces", "ons"],
            .pounds: ["lb", "lbs", "pound", "pounds", "libre"],
            .stones: ["st", "stone", "stones"],
            .celsius: ["c", "°c", "celsius", "santigrat"],
            .fahrenheit: ["f", "°f", "fahrenheit"],
            .kelvin: ["k", "kelvin"],
            .bits: ["bit", "bits"],
            .kilobits: ["kbit", "kilobit", "kilobits"],
            .megabits: ["mbit", "megabit", "megabits"],
            .gigabits: ["gbit", "gigabit", "gigabits"],
            .terabits: ["tbit", "terabit", "terabits"],
            .bytes: ["byte", "bytes", "bayt"],
            .kilobytes: ["kb", "kilobyte", "kilobytes"],
            .megabytes: ["mb", "megabyte", "megabytes"],
            .gigabytes: ["gb", "gigabyte", "gigabytes"],
            .terabytes: ["tb", "terabyte", "terabytes"],
            .kibibytes: ["kib", "kibibyte", "kibibytes"],
            .mebibytes: ["mib", "mebibyte", "mebibytes"],
            .gibibytes: ["gib", "gibibyte", "gibibytes"],
            .tebibytes: ["tib", "tebibyte", "tebibytes"],
            .milliseconds: ["ms", "millisecond", "milliseconds", "milisaniye"],
            .seconds: ["s", "sec", "second", "seconds", "sn", "saniye"],
            .minutes: ["min", "mins", "minute", "minutes", "dk", "dakika"],
            .hours: ["h", "hr", "hrs", "hour", "hours", "sa", "saat"],
            .days: ["d", "day", "days", "gün", "gun"],
            .weeks: ["wk", "week", "weeks", "hafta"]
        ]
        // Unique keys: an alias listed twice stops the first conversion test instead of resolving by chance.
        return Dictionary(uniqueKeysWithValues: table.flatMap { unit, words in words.map { ($0, unit) } })
    }()

    init?(alias: String) {
        guard let unit = Self.exactAliases[alias] ?? Self.aliases[alias.lowercased()] else { return nil }
        self = unit
    }

    var family: Family {
        switch self {
        case .millimeters, .centimeters, .meters, .kilometers, .inches, .feet, .yards, .miles, .nauticalMiles: .length
        case .milligrams, .grams, .kilograms, .metricTons, .ounces, .pounds, .stones: .mass
        case .celsius, .fahrenheit, .kelvin: .temperature
        case .bits, .kilobits, .megabits, .gigabits, .terabits, .bytes, .kilobytes, .megabytes, .gigabytes, .terabytes,
             .kibibytes, .mebibytes, .gibibytes, .tebibytes: .dataSize
        case .milliseconds, .seconds, .minutes, .hours, .days, .weeks: .duration
        }
    }

    /// Shown after the numbers; fixed rather than `MeasurementFormatter`'s, which varies by locale and width.
    var symbol: String {
        switch self {
        case .millimeters: "mm"
        case .centimeters: "cm"
        case .meters: "m"
        case .kilometers: "km"
        case .inches: "in"
        case .feet: "ft"
        case .yards: "yd"
        case .miles: "mi"
        case .nauticalMiles: "nmi"
        case .milligrams: "mg"
        case .grams: "g"
        case .kilograms: "kg"
        case .metricTons: "t"
        case .ounces: "oz"
        case .pounds: "lb"
        case .stones: "st"
        case .celsius: "°C"
        case .fahrenheit: "°F"
        case .kelvin: "K"
        case .bits: "bit"
        case .kilobits: "kbit"
        case .megabits: "Mbit"
        case .gigabits: "Gbit"
        case .terabits: "Tbit"
        case .bytes: "B"
        case .kilobytes: "KB"
        case .megabytes: "MB"
        case .gigabytes: "GB"
        case .terabytes: "TB"
        case .kibibytes: "KiB"
        case .mebibytes: "MiB"
        case .gibibytes: "GiB"
        case .tebibytes: "TiB"
        case .milliseconds: "ms"
        case .seconds: "s"
        case .minutes: "min"
        case .hours: "h"
        case .days: "d"
        case .weeks: "wk"
        }
    }

    /// Built on use: `Dimension` is not `Sendable`, so the table cannot hold it. Foundation's mile, ounce, pound, stone
    /// and Fahrenheit carry rounded factors (1 mi = 1609.34 m), so those use the exact international definitions.
    var dimension: Dimension {
        switch self {
        case .millimeters: UnitLength.millimeters
        case .centimeters: UnitLength.centimeters
        case .meters: UnitLength.meters
        case .kilometers: UnitLength.kilometers
        case .inches: UnitLength.inches
        case .feet: UnitLength.feet
        case .yards: UnitLength.yards
        case .miles: UnitLength(symbol: "mi", converter: UnitConverterLinear(coefficient: 1_609.344))
        case .nauticalMiles: UnitLength.nauticalMiles
        case .milligrams: UnitMass.milligrams
        case .grams: UnitMass.grams
        case .kilograms: UnitMass.kilograms
        case .metricTons: UnitMass.metricTons
        case .ounces: UnitMass(symbol: "oz", converter: UnitConverterLinear(coefficient: 0.028_349_523_125))
        case .pounds: UnitMass(symbol: "lb", converter: UnitConverterLinear(coefficient: 0.453_592_37))
        case .stones: UnitMass(symbol: "st", converter: UnitConverterLinear(coefficient: 6.350_293_18))
        case .celsius: UnitTemperature.celsius
        case .fahrenheit: UnitTemperature(symbol: "°F", converter: UnitConverterLinear(coefficient: 5.0 / 9.0, constant: 459.67 * 5.0 / 9.0))
        case .kelvin: UnitTemperature.kelvin
        case .bits: UnitInformationStorage.bits
        case .kilobits: UnitInformationStorage.kilobits
        case .megabits: UnitInformationStorage.megabits
        case .gigabits: UnitInformationStorage.gigabits
        case .terabits: UnitInformationStorage.terabits
        case .bytes: UnitInformationStorage.bytes
        case .kilobytes: UnitInformationStorage.kilobytes
        case .megabytes: UnitInformationStorage.megabytes
        case .gigabytes: UnitInformationStorage.gigabytes
        case .terabytes: UnitInformationStorage.terabytes
        case .kibibytes: UnitInformationStorage.kibibytes
        case .mebibytes: UnitInformationStorage.mebibytes
        case .gibibytes: UnitInformationStorage.gibibytes
        case .tebibytes: UnitInformationStorage.tebibytes
        case .milliseconds: UnitDuration.milliseconds
        case .seconds: UnitDuration.seconds
        case .minutes: UnitDuration.minutes
        case .hours: UnitDuration.hours
        case .days: UnitDuration(symbol: "d", converter: UnitConverterLinear(coefficient: 86_400))
        case .weeks: UnitDuration(symbol: "wk", converter: UnitConverterLinear(coefficient: 604_800))
        }
    }
}
