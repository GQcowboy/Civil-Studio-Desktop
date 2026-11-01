import Foundation

/// A station range of a baseline that uses one assembly at one frequency.
public struct CorridorRegion: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var assemblyID: UUID
    public var startStation: Double
    public var endStation: Double
    /// Assembly insertion frequency along the baseline.
    public var frequency: Double

    public init(id: UUID = UUID(), assemblyID: UUID, startStation: Double, endStation: Double, frequency: Double = 20) {
        self.id = id
        self.assemblyID = assemblyID
        self.startStation = startStation
        self.endStation = endStation
        self.frequency = frequency
    }
}

/// Mirrors `Baseline`: a horizontal alignment paired with a profile.
public struct CorridorBaseline: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var alignmentID: UUID
    public var profileID: UUID
    public var regions: [CorridorRegion]

    public init(id: UUID = UUID(), alignmentID: UUID, profileID: UUID, regions: [CorridorRegion] = []) {
        self.id = id
        self.alignmentID = alignmentID
        self.profileID = profileID
        self.regions = regions
    }
}

/// Mirrors `Corridor` (`AeccRoadway.dbx`). The model (sections, feature lines,
/// surfaces, volumes) is derived by `CorridorBuilder` and not persisted.
public struct Corridor: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var description: String
    public var baselines: [CorridorBaseline]
    /// Surface used as the daylight target and for earthwork volumes.
    public var targetSurfaceID: UUID?
    public var buildTopSurface: Bool
    public var buildDatumSurface: Bool

    public init(id: UUID = UUID(), name: String, description: String = "", baselines: [CorridorBaseline] = [], targetSurfaceID: UUID? = nil, buildTopSurface: Bool = true, buildDatumSurface: Bool = true) {
        self.id = id
        self.name = name
        self.description = description
        self.baselines = baselines
        self.targetSurfaceID = targetSurfaceID
        self.buildTopSurface = buildTopSurface
        self.buildDatumSurface = buildDatumSurface
    }

    public var assemblyIDs: Set<UUID> { Set(baselines.flatMap { $0.regions.map(\.assemblyID) }) }
}

// MARK: - Derived model

/// A point of a corridor section placed in the drawing.
public struct CorridorPoint: Hashable, Sendable {
    public var offset: Double
    public var elevation: Double
    public var codes: [String]
    public var location: Point3D

    public init(offset: Double, elevation: Double, codes: [String], location: Point3D) {
        self.offset = offset; self.elevation = elevation; self.codes = codes; self.location = location
    }
}

public struct CorridorSection: Sendable {
    public var station: Double
    public var origin: Point2D
    public var direction: Vector2D
    public var baselineElevation: Double
    public var points: [CorridorPoint]
    public var links: [AssemblyLink]
    public var shapes: [AssemblyShape]
    /// Target surface elevations sampled across the section (offset, elevation).
    public var targetSamples: [SectionSample]
    public var cutArea: Double
    public var fillArea: Double

    /// Right-hand unit normal.
    public var right: Vector2D { Vector2D(dx: direction.dy, dy: -direction.dx) }

    public func polyline(linkCode code: String) -> [CorridorPoint] {
        var pts: [CorridorPoint] = []
        for l in links where l.codes.contains(code) { pts.append(points[l.from]); pts.append(points[l.to]) }
        pts.sort { $0.offset < $1.offset }
        var out: [CorridorPoint] = []
        for p in pts {
            if let last = out.last, abs(last.offset - p.offset) < 1e-9, abs(last.elevation - p.elevation) < 1e-9 { continue }
            out.append(p)
        }
        return out
    }
}

/// A feature line: the same point code joined across consecutive sections.
public struct CorridorFeatureLine: Hashable, Sendable {
    public var code: String
    public var side: AssemblySide?
    public var points: [Point3D]
}

public struct CorridorVolumeRow: Sendable {
    public var station: Double
    public var cutArea: Double
    public var fillArea: Double
    public var cutVolume: Double
    public var fillVolume: Double
    public var cumulativeCut: Double
    public var cumulativeFill: Double
}

public struct CorridorModel: Sendable {
    public var corridorID: UUID
    public var sections: [CorridorSection] = []
    public var featureLines: [CorridorFeatureLine] = []
    public var topSurface: TinSurface?
    public var datumSurface: TinSurface?
    public var volumes: [CorridorVolumeRow] = []
    public var warnings: [String] = []

    public var totalCut: Double { volumes.last?.cumulativeCut ?? 0 }
    public var totalFill: Double { volumes.last?.cumulativeFill ?? 0 }

    public var bounds: Bounds2D? { Bounds2D(points: sections.flatMap { $0.points.map { $0.location.plan } }) }

    public func section(nearest station: Double) -> CorridorSection? {
        sections.min { abs($0.station - station) < abs($1.station - station) }
    }
}
