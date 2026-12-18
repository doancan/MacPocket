import Foundation

public struct CurvePoint: Codable, Equatable, Sendable {
    public var celsius: Double
    public var percent: Double

    public init(celsius: Double, percent: Double) { self.celsius = celsius; self.percent = percent }
}

/// How the user wants a fan driven: by the system, at a fixed share of its range, or by temperature.
public enum FanProfile: Codable, Equatable, Sendable {
    case system
    case fixed(percent: Double)
    case curve([CurvePoint])
}

/// The temperature curves "Sıcaklığa göre" offers. Each idles at the fan's minimum while the Mac is cool and reaches
/// full speed before the helper's thermal trip (`ThermalGuard.tripCelsius`); they differ in how early they speed up. Stored as `.curve` points, so a saved
/// profile needs no new format, and a curve matching none of them keeps working as it is.
public enum FanCurvePreset: String, CaseIterable, Identifiable, Sendable {
    case quiet, balanced, cool

    public var id: String { rawValue }

    public var points: [CurvePoint] {
        switch self {
        case .quiet: [CurvePoint(celsius: 55, percent: 0), CurvePoint(celsius: 68, percent: 25),
                      CurvePoint(celsius: 78, percent: 65), CurvePoint(celsius: 88, percent: 100)]
        // The single curve offered before the presets; profiles saved then match it.
        case .balanced: [CurvePoint(celsius: 45, percent: 0), CurvePoint(celsius: 60, percent: 35),
                         CurvePoint(celsius: 75, percent: 75), CurvePoint(celsius: 85, percent: 100)]
        case .cool: [CurvePoint(celsius: 40, percent: 0), CurvePoint(celsius: 52, percent: 45),
                     CurvePoint(celsius: 66, percent: 85), CurvePoint(celsius: 78, percent: 100)]
        }
    }

    public var profile: FanProfile { .curve(points) }

    /// The preset a stored profile is, or nil for any other profile.
    public init?(profile: FanProfile) {
        guard case let .curve(points) = profile, let match = Self.allCases.first(where: { $0.points == points }) else { return nil }
        self = match
    }
}

/// Turns a profile and the current temperature into a target speed. A falling temperature only lowers the
/// speed once it is `hysteresis` degrees below the temperature that set the current speed, so the fans don't
/// hunt up and down around a curve point.
public struct FanCurveState: Sendable {
    public static let hysteresis = 3.0
    private var anchorTemperature: Double?

    public init() {}

    /// Nil means "leave the fan to the system".
    public mutating func targetRPM(profile: FanProfile, temperature: Double, range: ClosedRange<Double>) -> Double? {
        switch profile {
        case .system:
            anchorTemperature = nil
            return nil
        case let .fixed(percent):
            anchorTemperature = nil
            return Self.rpm(percent: percent, range: range)
        case let .curve(points):
            let sorted = points.sorted { $0.celsius < $1.celsius }
            guard !sorted.isEmpty else { anchorTemperature = nil; return nil }
            if let anchor = anchorTemperature, temperature < anchor, anchor - temperature < Self.hysteresis {
                return Self.rpm(percent: Self.percent(sorted, at: anchor), range: range)
            }
            anchorTemperature = temperature
            return Self.rpm(percent: Self.percent(sorted, at: temperature), range: range)
        }
    }

    /// The speed a share of the fan's range stands for: 0 % is the fan's minimum, not off.
    public static func rpm(percent: Double, range: ClosedRange<Double>) -> Double {
        let share = min(max(percent, 0), 100) / 100
        return range.lowerBound + (range.upperBound - range.lowerBound) * share
    }

    static func percent(_ sorted: [CurvePoint], at celsius: Double) -> Double {
        guard let first = sorted.first, let last = sorted.last else { return 0 }
        if celsius <= first.celsius { return first.percent }
        if celsius >= last.celsius { return last.percent }
        for (lower, upper) in zip(sorted, sorted.dropFirst()) where celsius <= upper.celsius {
            let span = upper.celsius - lower.celsius
            guard span > 0 else { return upper.percent }
            return lower.percent + (upper.percent - lower.percent) * (celsius - lower.celsius) / span
        }
        return last.percent
    }
}
