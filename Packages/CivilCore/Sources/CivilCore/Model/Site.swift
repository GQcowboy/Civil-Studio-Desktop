import Foundation

/// Mirrors `Parcel`: a closed figure of parcel segments. Civil 3D derives
/// parcels from a topology of segments in a site; here each parcel stores its
/// own boundary, which is what the tutorial subdivision workflows need.
public struct Parcel: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var number: Int
    public var name: String
    public var description: String
    /// Parcel style name: "Property", "Right of Way", "Single-Family", "Open Space"...
    public var style: String
    public var vertices: [Point2D]

    public init(id: UUID = UUID(), number: Int, name: String? = nil, description: String = "", style: String = "Property", vertices: [Point2D] = []) {
        self.id = id
        self.number = number
        self.name = name ?? "Property : \(number)"
        self.description = description
        self.style = style
        self.vertices = vertices
    }

    public static let styles = ["Property", "Right of Way", "Single-Family", "Multi-Family", "Open Space", "Easement"]

    public var area: Double { PolygonGeometry.area(vertices) }
    public var perimeter: Double { PolygonGeometry.perimeter(vertices, closed: true) }
    public var centroid: Point2D? { PolygonGeometry.centroid(vertices) }
    public var bounds: Bounds2D? { Bounds2D(points: vertices) }

    public func contains(_ p: Point2D) -> Bool { PolygonGeometry.contains(vertices, p) }

    /// Segment table as on the Civil 3D "Parcel Segments" tab.
    public var segments: [ParcelSegment] {
        guard vertices.count >= 2 else { return [] }
        var out: [ParcelSegment] = []
        for i in 0..<vertices.count {
            let a = vertices[i], b = vertices[(i + 1) % vertices.count]
            if i == vertices.count - 1 && vertices.count < 3 { break }
            out.append(ParcelSegment(index: i + 1, start: a, end: b))
        }
        return out
    }
}

public struct ParcelSegment: Hashable, Sendable {
    public var index: Int
    public var start: Point2D
    public var end: Point2D

    public var length: Double { start.distance(to: end) }
    /// Azimuth in degrees clockwise from north.
    public var azimuth: Double { Bearing.azimuthDegrees(from: start, to: end) }
    public var bearing: String { Bearing.quadrantBearing(from: start, to: end) }
}

/// Mirrors `FeatureLine`: a 3D polyline that grading and corridor targets use.
public struct FeatureLine: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var points: [Point3D]
    public var closed: Bool
    public var style: String

    public init(id: UUID = UUID(), name: String, points: [Point3D] = [], closed: Bool = false, style: String = "Basic Feature Line") {
        self.id = id
        self.name = name
        self.points = points
        self.closed = closed
        self.style = style
    }

    public var length: Double { PolygonGeometry.perimeter(points.map(\.plan), closed: closed) }
    public var bounds: Bounds2D? { Bounds2D(points: points.map(\.plan)) }

    public var elevationRange: ClosedRange<Double>? {
        guard let lo = points.map(\.z).min(), let hi = points.map(\.z).max() else { return nil }
        return lo...hi
    }

    /// For a closed feature line, the side that faces outward.
    public var outsideSide: GradingSide? {
        guard closed, points.count >= 3 else { return nil }
        return PolygonGeometry.isClockwise(points.map(\.plan)) ? .left : .right
    }

    /// Grade between consecutive points, in percent, for the "Elevation Editor".
    public func grades() -> [Double] {
        let segs = closed ? points.count : points.count - 1
        guard segs > 0 else { return [] }
        return (0..<segs).map { i in
            let a = points[i], b = points[(i + 1) % points.count]
            let d = a.plan.distance(to: b.plan)
            return d > 1e-9 ? (b.z - a.z) / d * 100 : 0
        }
    }

    /// Sets every vertex to the surface elevation (the "Elevations from Surface" command).
    public mutating func drape(on surface: SurfaceQuery) -> Int {
        var n = 0
        for i in points.indices {
            if let z = surface.elevation(at: points[i].plan) { points[i].z = z; n += 1 }
        }
        return n
    }
}

/// Mirrors `GradingCriteria`: how to project from a feature line.
public struct GradingCriteria: Hashable, Codable, Sendable {
    public enum Target: String, Codable, CaseIterable, Sendable {
        case surface = "Surface"
        case distance = "Distance"
        case elevation = "Elevation"
        case relativeElevation = "Relative Elevation"
    }

    public var target: Target
    /// Distance, absolute elevation or relative elevation depending on `target`.
    public var targetValue: Double
    /// Slope as H:V ratio for cut (grading up to the target).
    public var cutSlope: Double
    /// Slope as H:V ratio for fill (grading down to the target). For non-surface
    /// targets this is the single projection slope.
    public var fillSlope: Double
    /// For distance targets: project up (true) or down (false).
    public var slopeUp: Bool
    /// Maximum search distance for surface targets.
    public var maximumDistance: Double

    public init(target: Target = .surface, targetValue: Double = 0, cutSlope: Double = 2, fillSlope: Double = 3, slopeUp: Bool = false, maximumDistance: Double = 100) {
        self.target = target
        self.targetValue = targetValue
        self.cutSlope = cutSlope
        self.fillSlope = fillSlope
        self.slopeUp = slopeUp
        self.maximumDistance = maximumDistance
    }

    public static let standardCutFill = GradingCriteria()
}

public enum GradingSide: String, Codable, CaseIterable, Sendable {
    case left = "Left"
    case right = "Right"
}

/// Mirrors `Grading`: one projection from a feature line (the whole line).
public struct Grading: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var featureLineID: UUID
    public var side: GradingSide
    public var criteria: GradingCriteria
    public var targetSurfaceID: UUID?
    /// Spacing of projection lines along feature line edges.
    public var projectionInterval: Double

    public init(id: UUID = UUID(), name: String, featureLineID: UUID, side: GradingSide = .right, criteria: GradingCriteria = .standardCutFill, targetSurfaceID: UUID? = nil, projectionInterval: Double = 5) {
        self.id = id
        self.name = name
        self.featureLineID = featureLineID
        self.side = side
        self.criteria = criteria
        self.targetSurfaceID = targetSurfaceID
        self.projectionInterval = projectionInterval
    }
}

/// Mirrors `GradingGroup`: gradings whose result is one surface.
public struct GradingGroup: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var gradings: [Grading]
    public var buildSurface: Bool

    public init(id: UUID = UUID(), name: String, gradings: [Grading] = [], buildSurface: Bool = true) {
        self.id = id
        self.name = name
        self.gradings = gradings
        self.buildSurface = buildSurface
    }
}

/// Mirrors `Site`: the topology container for parcels, feature lines and grading groups.
public struct Site: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var parcels: [Parcel]
    public var featureLines: [FeatureLine]
    public var gradingGroups: [GradingGroup]

    public init(id: UUID = UUID(), name: String, parcels: [Parcel] = [], featureLines: [FeatureLine] = [], gradingGroups: [GradingGroup] = []) {
        self.id = id
        self.name = name
        self.parcels = parcels
        self.featureLines = featureLines
        self.gradingGroups = gradingGroups
    }

    public var nextParcelNumber: Int { (parcels.map(\.number).max() ?? 0) + 1 }

    public func featureLine(id: UUID?) -> FeatureLine? {
        guard let id else { return nil }
        return featureLines.first { $0.id == id }
    }

    public var bounds: Bounds2D? {
        var b: Bounds2D? = nil
        for p in parcels { b = Bounds2D.union(b, p.bounds) }
        for f in featureLines { b = Bounds2D.union(b, f.bounds) }
        return b
    }
}
