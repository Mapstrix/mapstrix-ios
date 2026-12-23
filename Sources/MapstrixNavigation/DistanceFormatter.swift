import Foundation
import MapstrixCoreNavigation

/// Distance units for navigation text, like `NavigationSettings.shared.distanceUnit` in Mapbox.
public enum DistanceUnit: String { case imperial, metric }

/// App-wide navigation settings, like MapboxNavigation's `NavigationSettings`.
public final class NavigationSettings {
    public static let shared = NavigationSettings()
    /// Imperial (yards and miles) by default: Mapstrix is UK-first.
    public var distanceUnit: DistanceUnit = .imperial
    public var voiceMuted = false
    public var voiceVolume: Float = 1
}

/// Distance and time text. Imperial follows UK road practice: yards up to a quarter mile, then miles.
/// Metric: metres up to 1 km, then kilometres. Same rules as the Android SDK.
public enum DistanceFormatter {
    public struct Parts: Equatable, CustomStringConvertible {
        public let value: String
        public let unit: String
        public var description: String { "\(value) \(unit)" }
    }

    static let metersPerMile = 1609.344
    static let metersPerYard = 0.9144

    public static func parts(_ meters: Double, unit: DistanceUnit = NavigationSettings.shared.distanceUnit) -> Parts {
        let m = max(meters, 0)
        switch unit {
        case .imperial:
            return m < metersPerMile / 4 ? Parts(value: String(roundShort(m / metersPerYard)), unit: "yd") : Parts(value: decimal(m / metersPerMile), unit: "mi")
        case .metric:
            return m < 1000 ? Parts(value: String(roundShort(m)), unit: "m") : Parts(value: decimal(m / 1000), unit: "km")
        }
    }

    public static func string(_ meters: Double, unit: DistanceUnit = NavigationSettings.shared.distanceUnit) -> String { parts(meters, unit: unit).description }

    /// The same rounded distance, for system displays that write the text themselves (CarPlay).
    public static func measurement(_ meters: Double, unit: DistanceUnit = NavigationSettings.shared.distanceUnit) -> Measurement<UnitLength> {
        let p = parts(meters, unit: unit)
        let units: [String: UnitLength] = ["yd": .yards, "mi": .miles, "m": .meters, "km": .kilometers]
        return Measurement(value: Double(p.value) ?? 0, unit: units[p.unit] ?? .meters)
    }

    /// `45 min`, `1 hr 5 min`, `< 1 min`.
    public static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes < 1 { return "< 1 min" }
        let h = minutes / 60, min = minutes % 60
        return h == 0 ? "\(min) min" : min == 0 ? "\(h) hr" : "\(h) hr \(min) min"
    }

    /// Small distances to 10, larger to 50: what a driver can use at a glance.
    static func roundShort(_ v: Double) -> Int { v < 100 ? max(Int((v / 10).rounded()) * 10, 10) : Int((v / 50).rounded()) * 50 }

    static func decimal(_ v: Double) -> String {
        if v >= 10 { return String(Int(v.rounded())) }
        let s = String(format: "%.1f", locale: Locale(identifier: "en_GB"), v)
        return s.hasSuffix(".0") ? String(s.dropLast(2)) : s
    }
}
