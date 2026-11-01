import Foundation

/// The drawing-level container. In Civil 3D these collections live in the DWG
/// and are shown in the Toolspace Prospector tree in this order.
public struct Project: Codable, Hashable, Sendable {
    public static let formatVersion = 2

    public var formatVersion: Int
    public var name: String
    public var linearUnit: LinearUnit
    public var points: [CogoPoint]
    public var pointGroups: [PointGroup]
    public var surfaces: [TinSurface]
    public var alignments: [Alignment]
    public var sites: [Site]
    public var assemblies: [Assembly]
    public var corridors: [Corridor]
    public var pipeNetworks: [PipeNetwork]

    public init(name: String = "Drawing1", linearUnit: LinearUnit = .meter) {
        self.formatVersion = Project.formatVersion
        self.name = name
        self.linearUnit = linearUnit
        self.points = []
        self.pointGroups = [PointGroup.allPoints()]
        self.surfaces = []
        self.alignments = []
        self.sites = []
        self.assemblies = []
        self.corridors = []
        self.pipeNetworks = []
    }

    private enum CodingKeys: String, CodingKey {
        case formatVersion, name, linearUnit, points, pointGroups, surfaces, alignments, sites, assemblies, corridors, pipeNetworks
    }

    /// Format 1 documents lack the design collections added in format 2.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try c.decodeIfPresent(Int.self, forKey: .formatVersion) ?? 1
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Drawing1"
        linearUnit = try c.decodeIfPresent(LinearUnit.self, forKey: .linearUnit) ?? .meter
        points = try c.decodeIfPresent([CogoPoint].self, forKey: .points) ?? []
        pointGroups = try c.decodeIfPresent([PointGroup].self, forKey: .pointGroups) ?? [PointGroup.allPoints()]
        surfaces = try c.decodeIfPresent([TinSurface].self, forKey: .surfaces) ?? []
        alignments = try c.decodeIfPresent([Alignment].self, forKey: .alignments) ?? []
        sites = try c.decodeIfPresent([Site].self, forKey: .sites) ?? []
        assemblies = try c.decodeIfPresent([Assembly].self, forKey: .assemblies) ?? []
        corridors = try c.decodeIfPresent([Corridor].self, forKey: .corridors) ?? []
        pipeNetworks = try c.decodeIfPresent([PipeNetwork].self, forKey: .pipeNetworks) ?? []
        formatVersion = Project.formatVersion
    }

    public var nextPointNumber: Int { (points.map(\.number).max() ?? 0) + 1 }

    public func surface(id: UUID?) -> TinSurface? {
        guard let id else { return nil }
        return surfaces.first { $0.id == id }
    }

    public func pointGroup(id: UUID?) -> PointGroup? {
        guard let id else { return nil }
        return pointGroups.first { $0.id == id }
    }

    public func alignment(id: UUID?) -> Alignment? {
        guard let id else { return nil }
        return alignments.first { $0.id == id }
    }

    public func site(id: UUID?) -> Site? {
        guard let id else { return nil }
        return sites.first { $0.id == id }
    }

    public func assembly(id: UUID?) -> Assembly? {
        guard let id else { return nil }
        return assemblies.first { $0.id == id }
    }

    public func corridor(id: UUID?) -> Corridor? {
        guard let id else { return nil }
        return corridors.first { $0.id == id }
    }

    public func pipeNetwork(id: UUID?) -> PipeNetwork? {
        guard let id else { return nil }
        return pipeNetworks.first { $0.id == id }
    }

    /// Plan extents of everything in the drawing.
    public var bounds: Bounds2D? {
        var b = Bounds2D(points: points.map { $0.location.plan })
        for s in surfaces { b = Bounds2D.union(b, s.bounds) }
        for a in alignments { b = Bounds2D.union(b, Bounds2D(points: a.pis.map(\.location))) }
        for s in sites { b = Bounds2D.union(b, s.bounds) }
        for n in pipeNetworks { b = Bounds2D.union(b, n.bounds) }
        return b
    }

    /// Civil 3D rejects duplicate names within a collection.
    public func uniqueName(_ base: String, existing: [String]) -> String {
        if !existing.contains(base) { return base }
        var i = 1
        while existing.contains("\(base) (\(i))") { i += 1 }
        return "\(base) (\(i))"
    }

    /// Adds points, renumbering collisions the way the Civil 3D point import
    /// "Add an offset" / "Sequence from" resolution does.
    public mutating func addPoints(_ incoming: [CogoPoint]) -> Int {
        var used = Set(points.map(\.number))
        var next = nextPointNumber
        var added = 0
        for var p in incoming {
            if used.contains(p.number) {
                while used.contains(next) { next += 1 }
                p.number = next
            }
            used.insert(p.number)
            points.append(p)
            added += 1
        }
        return added
    }

    /// The default site, created on demand (Civil 3D's "Site 1").
    public mutating func defaultSiteIndex() -> Int {
        if sites.isEmpty { sites.append(Site(name: "Site 1")) }
        return 0
    }
}
