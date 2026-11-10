import Foundation

/// Drawing linear unit, as declared by the LandXML `<Units>` element and the
/// Civil 3D drawing settings.
public enum LinearUnit: String, Codable, CaseIterable, Sendable {
    case meter
    case foot
    case usSurveyFoot

    public var abbreviation: String {
        switch self {
        case .meter: return "m"
        case .foot: return "ft"
        case .usSurveyFoot: return "ft (US)"
        }
    }

    public var landXMLName: String {
        switch self {
        case .meter: return "meter"
        case .foot: return "foot"
        case .usSurveyFoot: return "USSurveyFoot"
        }
    }

    public var isMetric: Bool { self == .meter }

    /// Default station interval for major ticks, matching Civil 3D's
    /// metric (100 m) and imperial (100 ft) defaults.
    public var defaultMajorStationInterval: Double { 100 }
    public var defaultMinorStationInterval: Double { isMetric ? 20 : 50 }
    public var defaultMajorContourInterval: Double { isMetric ? 5 : 10 }
    public var defaultMinorContourInterval: Double { isMetric ? 1 : 2 }
}

/// Formats a station value like Civil 3D: `1+250.00` for metric
/// (kilometre+metre) or `12+50.00` for imperial (hundreds).
public struct StationFormatter: Sendable {
    public var unit: LinearUnit
    public var decimals: Int

    public init(unit: LinearUnit, decimals: Int = 2) {
        self.unit = unit
        self.decimals = decimals
    }

    public func string(for station: Double) -> String {
        let divisor: Double = unit.isMetric ? 1000 : 100
        let negative = station < 0
        let s = abs(station)
        let whole = floor(s / divisor)
        let rem = s - whole * divisor
        let remWidth = unit.isMetric ? 3 : 2
        let remString = String(format: "%0\(remWidth + (decimals > 0 ? decimals + 1 : 0)).\(decimals)f", rem)
        return (negative ? "-" : "") + "\(Int(whole))+\(remString)"
    }
}

/// How earthwork quantities are reported: cubic yards and short tons in foot
/// drawings, cubic metres and tonnes in metric ones (what Civil 3D's
/// quantity takeoff and volume reports show).
public struct QuantityUnits: Hashable, Sendable {
    public var linear: LinearUnit
    public init(_ linear: LinearUnit) { self.linear = linear }

    /// Multiplies a volume in drawing units cubed into the reporting unit.
    public var volumeFactor: Double { linear.isMetric ? 1 : 1.0 / 27 }
    /// "yd³" / "m³".
    public var volumeLabel: String { linear.isMetric ? "m³" : "yd³" }
    /// "tons" (short tons) / "t" (tonnes).
    public var weightLabel: String { linear.isMetric ? "t" : "tons" }
    /// "t/yd³" / "t/m³".
    public var densityLabel: String { linear.isMetric ? "t/m³" : "t/yd³" }

    /// A volume in drawing units cubed, in the reporting unit.
    public func volume(_ v: Double) -> Double { v * volumeFactor }
    /// Tons of a volume (drawing units cubed) at a unit weight per reporting unit.
    public func tons(_ v: Double, unitWeight: Double?) -> Double? { unitWeight.map { volume(v) * $0 } }
}
