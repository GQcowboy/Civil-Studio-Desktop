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

/// The unit volumes are reported in. One setting for the drawing, used by every
/// report, panel and agent tool that shows a volume.
public enum VolumeUnit: String, Codable, CaseIterable, Sendable {
    case cubicYard, cubicFoot, cubicMeter

    /// What earthwork is measured in where the drawing's unit is used: cubic yards for feet, cubic metres for metres.
    public static func standard(for linear: LinearUnit) -> VolumeUnit { linear.isMetric ? .cubicMeter : .cubicYard }

    public var name: String {
        switch self {
        case .cubicYard: return "Cubic yards"
        case .cubicFoot: return "Cubic feet"
        case .cubicMeter: return "Cubic metres"
        }
    }
    /// "yd³", "ft³", "m³".
    public var label: String {
        switch self {
        case .cubicYard: return "yd³"
        case .cubicFoot: return "ft³"
        case .cubicMeter: return "m³"
        }
    }
    /// "cu yd", "cu ft", "cu m": for files and readers that do not take a superscript.
    public var plainLabel: String {
        switch self {
        case .cubicYard: return "cu yd"
        case .cubicFoot: return "cu ft"
        case .cubicMeter: return "cu m"
        }
    }

    /// Metres in one of the drawing's units.
    static func metres(per linear: LinearUnit) -> Double {
        switch linear {
        case .meter: return 1
        case .foot: return 0.3048
        case .usSurveyFoot: return 1200.0 / 3937.0
        }
    }

    /// Multiplies a volume in the drawing's units cubed into this unit.
    public func factor(from linear: LinearUnit) -> Double {
        // Cubic feet of a foot drawing and cubic yards of it are exact; the rest go through metres.
        switch (self, linear.isMetric) {
        case (.cubicFoot, false): return 1
        case (.cubicYard, false): return 1.0 / 27
        case (.cubicMeter, true): return 1
        default:
            let cubicMetres = pow(VolumeUnit.metres(per: linear), 3)
            switch self {
            case .cubicMeter: return cubicMetres
            case .cubicFoot: return cubicMetres / pow(0.3048, 3)
            case .cubicYard: return cubicMetres / pow(0.9144, 3)
            }
        }
    }
}

/// Turns volumes in the drawing's units cubed into the drawing's volume unit, as numbers and as text.
public struct VolumeFormat: Hashable, Sendable {
    public var unit: VolumeUnit
    public var linear: LinearUnit

    public init(unit: VolumeUnit, linear: LinearUnit) { self.unit = unit; self.linear = linear }

    public var label: String { unit.label }
    public func value(_ cubicDrawingUnits: Double) -> Double { cubicDrawingUnits * unit.factor(from: linear) }
    /// "1,234.5 yd³".
    public func string(_ cubicDrawingUnits: Double, decimals: Int = 1) -> String { number(cubicDrawingUnits, decimals: decimals) + " " + unit.label }
    /// "1,234.5": the number alone, with thousands separators.
    public func number(_ cubicDrawingUnits: Double, decimals: Int = 1) -> String { VolumeFormat.grouped(value(cubicDrawingUnits), decimals: decimals) }

    public static func grouped(_ v: Double, decimals: Int) -> String {
        let plain = String(format: "%.\(decimals)f", abs(v))
        let parts = plain.split(separator: ".", omittingEmptySubsequences: false)
        var whole = String(parts[0])
        var out = ""
        while whole.count > 3 { out = "," + whole.suffix(3) + out; whole.removeLast(3) }
        out = whole + out
        if parts.count > 1 { out += "." + parts[1] }
        return (v < 0 && Double(plain) != 0 ? "-" : "") + out
    }
}

/// How earthwork quantities are priced and weighed: unit costs and unit weights
/// are per cubic yard (short tons) in foot drawings and per cubic metre (tonnes)
/// in metric ones, whatever unit volumes are reported in (`reporting`).
public struct QuantityUnits: Hashable, Sendable {
    public var linear: LinearUnit
    /// The unit volumes are shown in (the drawing's volume unit).
    public var reporting: VolumeUnit
    public init(_ linear: LinearUnit, reporting: VolumeUnit? = nil) { self.linear = linear; self.reporting = reporting ?? .standard(for: linear) }

    /// A volume in drawing units cubed, in the unit volumes are shown in.
    public func reported(_ v: Double) -> Double { v * reporting.factor(from: linear) }
    public var reportedLabel: String { reporting.label }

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
