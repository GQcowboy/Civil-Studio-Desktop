import Foundation

/// Mirrors `Structure` (`AeccNetwork.dbx`): a node of a gravity network.
public struct PipeStructure: Identifiable, Hashable, Codable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case manhole = "Concentric Cylindrical Structure"
        case catchBasin = "Rectangular Structure"
        case headwall = "Headwall"
        case null = "Null Structure"
    }

    public var id: UUID
    public var name: String
    public var kind: Kind
    public var location: Point2D
    public var rimElevation: Double
    public var sumpElevation: Double
    /// Inner diameter (or width for rectangular structures).
    public var diameter: Double

    public init(id: UUID = UUID(), name: String, kind: Kind = .manhole, location: Point2D, rimElevation: Double, sumpElevation: Double, diameter: Double = 1.2) {
        self.id = id
        self.name = name
        self.kind = kind
        self.location = location
        self.rimElevation = rimElevation
        self.sumpElevation = sumpElevation
        self.diameter = diameter
    }

    public var depth: Double { rimElevation - sumpElevation }
}

/// Mirrors `Pipe`: a circular gravity pipe between two structures.
public struct Pipe: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var startStructureID: UUID
    public var endStructureID: UUID
    public var innerDiameter: Double
    public var wallThickness: Double
    public var startInvert: Double
    public var endInvert: Double
    public var material: String

    public init(id: UUID = UUID(), name: String, startStructureID: UUID, endStructureID: UUID, innerDiameter: Double, wallThickness: Double = 0.05, startInvert: Double, endInvert: Double, material: String = "Concrete") {
        self.id = id
        self.name = name
        self.startStructureID = startStructureID
        self.endStructureID = endStructureID
        self.innerDiameter = innerDiameter
        self.wallThickness = wallThickness
        self.startInvert = startInvert
        self.endInvert = endInvert
        self.material = material
    }

    public var outerDiameter: Double { innerDiameter + 2 * wallThickness }
    public var startCrown: Double { startInvert + innerDiameter }
    public var endCrown: Double { endInvert + innerDiameter }
}

/// The subset of a Civil 3D parts list the layout tools need.
public struct PipeNetworkDefaults: Hashable, Codable, Sendable {
    public var pipeDiameter: Double
    public var wallThickness: Double
    public var structureDiameter: Double
    public var structureKind: PipeStructure.Kind
    public var minimumCover: Double
    /// Minimum pipe slope in percent.
    public var minimumSlope: Double
    public var sumpDepth: Double
    public var material: String

    public init(pipeDiameter: Double = 0.45, wallThickness: Double = 0.05, structureDiameter: Double = 1.2, structureKind: PipeStructure.Kind = .manhole, minimumCover: Double = 1.0, minimumSlope: Double = 0.5, sumpDepth: Double = 0.3, material: String = "Concrete") {
        self.pipeDiameter = pipeDiameter
        self.wallThickness = wallThickness
        self.structureDiameter = structureDiameter
        self.structureKind = structureKind
        self.minimumCover = minimumCover
        self.minimumSlope = minimumSlope
        self.sumpDepth = sumpDepth
        self.material = material
    }

    public static func stock(metric: Bool) -> PipeNetworkDefaults {
        metric ? PipeNetworkDefaults() : PipeNetworkDefaults(pipeDiameter: 1.5, wallThickness: 0.17, structureDiameter: 4, minimumCover: 3, minimumSlope: 0.5, sumpDepth: 1)
    }
}

/// Mirrors `Network`: structures and pipes with a reference surface (rims) and
/// reference alignment (profile projection).
public struct PipeNetwork: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var description: String
    public var structures: [PipeStructure]
    public var pipes: [Pipe]
    public var referenceSurfaceID: UUID?
    public var referenceAlignmentID: UUID?
    public var defaults: PipeNetworkDefaults

    public init(id: UUID = UUID(), name: String, description: String = "", structures: [PipeStructure] = [], pipes: [Pipe] = [], referenceSurfaceID: UUID? = nil, referenceAlignmentID: UUID? = nil, defaults: PipeNetworkDefaults = PipeNetworkDefaults()) {
        self.id = id
        self.name = name
        self.description = description
        self.structures = structures
        self.pipes = pipes
        self.referenceSurfaceID = referenceSurfaceID
        self.referenceAlignmentID = referenceAlignmentID
        self.defaults = defaults
    }

    public func structure(id: UUID?) -> PipeStructure? {
        guard let id else { return nil }
        return structures.first { $0.id == id }
    }

    public func pipe(id: UUID?) -> Pipe? {
        guard let id else { return nil }
        return pipes.first { $0.id == id }
    }

    public func pipes(connectedTo structureID: UUID) -> [Pipe] {
        pipes.filter { $0.startStructureID == structureID || $0.endStructureID == structureID }
    }

    public var bounds: Bounds2D? { Bounds2D(points: structures.map(\.location)) }

    /// Appends a structure at `location` with its rim at `rim`, connecting it
    /// to the previous structure with a pipe that honours minimum cover and
    /// minimum slope: the Pipe Network Layout Tools "Pipes and Structures" mode.
    @discardableResult
    public mutating func appendStructure(at location: Point2D, rim: Double, connectTo previous: UUID? = nil) -> PipeStructure {
        let d = defaults
        let n = structures.count + 1
        var s = PipeStructure(name: "Structure - (\(n))", kind: d.structureKind, location: location, rimElevation: rim, sumpElevation: rim - d.minimumCover - d.pipeDiameter - d.sumpDepth, diameter: d.structureDiameter)
        if let prevID = previous ?? structures.last?.id, let prev = structure(id: prevID) {
            let length = prev.location.distance(to: location)
            // Start invert: lowest existing invert at the previous structure, else cover-controlled.
            let existing = pipes(connectedTo: prev.id).map { $0.startStructureID == prev.id ? $0.startInvert : $0.endInvert }.min()
            let startInvert = existing ?? (prev.rimElevation - d.minimumCover - d.pipeDiameter)
            let endInvert = min(startInvert - length * d.minimumSlope / 100, rim - d.minimumCover - d.pipeDiameter)
            let pipe = Pipe(name: "Pipe - (\(pipes.count + 1))", startStructureID: prev.id, endStructureID: s.id, innerDiameter: d.pipeDiameter, wallThickness: d.wallThickness, startInvert: startInvert, endInvert: endInvert, material: d.material)
            pipes.append(pipe)
            s.sumpElevation = endInvert - d.sumpDepth
            // Deepen the previous structure if the new pipe sits below its sump.
            if let i = structures.firstIndex(where: { $0.id == prev.id }), structures[i].sumpElevation > startInvert - d.sumpDepth {
                structures[i].sumpElevation = startInvert - d.sumpDepth
            }
        }
        structures.append(s)
        return s
    }

    public mutating func removeStructure(_ id: UUID) {
        structures.removeAll { $0.id == id }
        pipes.removeAll { $0.startStructureID == id || $0.endStructureID == id }
    }
}

public enum PipeGeometry {
    /// 2D length between structure centres.
    public static func length(_ pipe: Pipe, in network: PipeNetwork) -> Double? {
        guard let a = network.structure(id: pipe.startStructureID), let b = network.structure(id: pipe.endStructureID) else { return nil }
        return a.location.distance(to: b.location)
    }

    /// Slope in percent, positive when falling from start to end.
    public static func slopePercent(_ pipe: Pipe, in network: PipeNetwork) -> Double? {
        guard let l = length(pipe, in: network), l > 1e-9 else { return nil }
        return (pipe.startInvert - pipe.endInvert) / l * 100
    }

    /// Depth of cover at both ends against a surface.
    public static func cover(_ pipe: Pipe, in network: PipeNetwork, surface: SurfaceQuery) -> (start: Double?, end: Double?) {
        guard let a = network.structure(id: pipe.startStructureID), let b = network.structure(id: pipe.endStructureID) else { return (nil, nil) }
        let cs = surface.elevation(at: a.location).map { $0 - (pipe.startInvert + pipe.outerDiameter - pipe.wallThickness) }
        let ce = surface.elevation(at: b.location).map { $0 - (pipe.endInvert + pipe.outerDiameter - pipe.wallThickness) }
        return (cs, ce)
    }

    /// Full-flow capacity by Manning's equation (m³/s or ft³/s with n=0.013).
    public static func manningCapacity(_ pipe: Pipe, in network: PipeNetwork, n: Double = 0.013, metric: Bool) -> Double? {
        guard let s = slopePercent(pipe, in: network), s > 0 else { return nil }
        let d = pipe.innerDiameter
        let area = Double.pi * d * d / 4
        let r = d / 4
        let k = metric ? 1.0 : 1.486
        return k / n * area * pow(r, 2.0 / 3.0) * pow(s / 100, 0.5)
    }

    /// Structures projected onto an alignment: station/offset of each.
    public static func stationOffsets(_ network: PipeNetwork, alignment: AlignmentGeometry) -> [UUID: (station: Double, offset: Double)] {
        var out: [UUID: (Double, Double)] = [:]
        for s in network.structures {
            if let so = alignment.stationOffset(of: s.location) { out[s.id] = (so.station, so.offset) }
        }
        return out
    }
}
