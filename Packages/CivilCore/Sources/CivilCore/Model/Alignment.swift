import Foundation

/// A point of intersection in an alignment layout, with the radius of the
/// free curve fitted at that PI (0 or nil = no curve). This is the
/// "Alignment Creation Tools: Tangent-Tangent (With Curves)" model.
public struct AlignmentPI: Hashable, Codable, Sendable {
    public var location: Point2D
    public var radius: Double?

    public init(location: Point2D, radius: Double? = nil) {
        self.location = location
        self.radius = radius
    }
}

/// Mirrors `Alignment` (type Centerline). Geometry is derived from PIs; the
/// solved entities (`AlignmentLine`, `AlignmentArc`) are computed by
/// `AlignmentGeometry`.
public struct Alignment: Identifiable, Hashable, Codable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case centerline = "Centerline"
        case offset = "Offset"
        case curbReturn = "Curb Return"
        case rail = "Rail"
        case miscellaneous = "Miscellaneous"
    }

    public var id: UUID
    public var name: String
    public var description: String
    public var kind: Kind
    public var startingStation: Double
    public var pis: [AlignmentPI]
    public var defaultCurveRadius: Double
    public var majorStationInterval: Double
    public var minorStationInterval: Double
    public var profiles: [Profile]
    public var sampleLineGroups: [SampleLineGroup]
    /// Entities imported from LandXML (which may include compound/reverse
    /// curves the PI layout cannot express). Used verbatim until the PIs are
    /// edited, at which point the layout is re-solved from the PIs.
    public var importedEntities: [AlignmentEntity]?

    public init(id: UUID = UUID(), name: String, description: String = "", kind: Kind = .centerline, startingStation: Double = 0, pis: [AlignmentPI] = [], defaultCurveRadius: Double = 200, majorStationInterval: Double = 100, minorStationInterval: Double = 20, profiles: [Profile] = [], sampleLineGroups: [SampleLineGroup] = [], importedEntities: [AlignmentEntity]? = nil) {
        self.id = id
        self.name = name
        self.description = description
        self.kind = kind
        self.startingStation = startingStation
        self.pis = pis
        self.defaultCurveRadius = defaultCurveRadius
        self.majorStationInterval = majorStationInterval
        self.minorStationInterval = minorStationInterval
        self.profiles = profiles
        self.sampleLineGroups = sampleLineGroups
        self.importedEntities = importedEntities
    }

    /// Replaces the PI layout; drops imported entities so geometry follows the PIs.
    public mutating func editPIs(_ change: (inout [AlignmentPI]) -> Void) {
        change(&pis)
        importedEntities = nil
    }
}

/// Solved horizontal entity.
public enum AlignmentEntity: Hashable, Codable, Sendable {
    case line(start: Point2D, end: Point2D)
    /// `clockwise` true means the curve turns right when travelling along it.
    case arc(start: Point2D, end: Point2D, center: Point2D, radius: Double, clockwise: Bool, pi: Point2D)

    public var start: Point2D {
        switch self {
        case .line(let s, _): return s
        case .arc(let s, _, _, _, _, _): return s
        }
    }

    public var end: Point2D {
        switch self {
        case .line(_, let e): return e
        case .arc(_, let e, _, _, _, _): return e
        }
    }

    public var length: Double {
        switch self {
        case .line(let s, let e):
            return s.distance(to: e)
        case .arc(_, _, _, let r, _, _):
            return r * abs(sweepAngle)
        }
    }

    /// Signed sweep in radians (positive = counter-clockwise).
    public var sweepAngle: Double {
        guard case .arc(let s, let e, let c, _, let cw, _) = self else { return 0 }
        let a0 = (s - c).angle, a1 = (e - c).angle
        var d = a1 - a0
        if cw {
            while d > 0 { d -= 2 * .pi }
            while d <= -2 * .pi { d += 2 * .pi }
        } else {
            while d < 0 { d += 2 * .pi }
            while d >= 2 * .pi { d -= 2 * .pi }
        }
        return d
    }

    public var isCurve: Bool {
        if case .arc = self { return true }
        return false
    }
}
