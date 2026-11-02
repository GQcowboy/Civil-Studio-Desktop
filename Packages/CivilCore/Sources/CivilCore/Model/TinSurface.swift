import Foundation

/// A triangle of a TIN, indices into `TinSurface.vertices`.
public struct TinTriangle: Hashable, Codable, Sendable {
    public var a: Int
    public var b: Int
    public var c: Int

    public init(_ a: Int, _ b: Int, _ c: Int) {
        self.a = a; self.b = b; self.c = c
    }

    public var indices: [Int] { [a, b, c] }
}

/// One entry of a surface's definition (Civil 3D's Definition tree: point
/// groups, point files, breaklines, drawing objects).
public enum SurfaceDefinitionItem: Hashable, Codable, Sendable, Identifiable {
    case pointGroup(UUID)
    /// COGO points by number (survey points added directly).
    case points([Int])
    /// A superline used as a breakline.
    case breakline(site: UUID, line: UUID)
    /// A drawing line/polyline (at its elevation) used as a breakline.
    case entityBreakline(UUID)
    /// Drawing point entities (at their elevation) as surface points.
    case entityPoints([UUID])

    public var id: String {
        switch self {
        case .pointGroup(let g): return "group:\(g)"
        case .points(let n): return "points:\(n.count):\(n.first ?? 0)-\(n.last ?? 0)"
        case .breakline(_, let l): return "breakline:\(l)"
        case .entityBreakline(let e): return "entity:\(e)"
        case .entityPoints(let e): return "entitypoints:\(e.count):\(e.first?.uuidString ?? "")"
        }
    }
}

/// Mirrors `TinSurface`: vertices + faces, with a definition that records
/// where the data came from (point groups, points, breaklines, drawing objects)
/// so the surface can be rebuilt when they change.
public struct TinSurface: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var description: String
    public var vertices: [Point3D]
    public var triangles: [TinTriangle]
    public var definition: [SurfaceDefinitionItem]
    public var majorContourInterval: Double
    public var minorContourInterval: Double
    /// Civil 3D's "Maximum triangle length" build option: edges longer than
    /// this on the hull are removed. `nil` keeps every Delaunay triangle.
    public var maximumTriangleLength: Double?

    public init(id: UUID = UUID(), name: String, description: String = "", vertices: [Point3D] = [], triangles: [TinTriangle] = [], sourcePointGroupID: UUID? = nil, definition: [SurfaceDefinitionItem] = [], majorContourInterval: Double = 5, minorContourInterval: Double = 1, maximumTriangleLength: Double? = nil) {
        self.id = id
        self.name = name
        self.description = description
        self.vertices = vertices
        self.triangles = triangles
        self.definition = definition
        if let g = sourcePointGroupID, !definition.contains(.pointGroup(g)) { self.definition.insert(.pointGroup(g), at: 0) }
        self.majorContourInterval = majorContourInterval
        self.minorContourInterval = minorContourInterval
        self.maximumTriangleLength = maximumTriangleLength
    }

    /// The first point group in the definition (what older code called the source).
    public var sourcePointGroupID: UUID? {
        for item in definition { if case .pointGroup(let g) = item { return g } }
        return nil
    }

    /// Whether the surface can be rebuilt from its definition.
    public var isRebuildable: Bool { !definition.isEmpty }

    private enum CodingKeys: String, CodingKey { case id, name, description, vertices, triangles, sourcePointGroupID, definition, majorContourInterval, minorContourInterval, maximumTriangleLength }

    public var bounds: Bounds2D? { Bounds2D(points: vertices.map(\.plan)) }

    /// Edges used by exactly one triangle: the outer boundary (and any holes).
    public func boundaryEdges() -> [(Int, Int)] {
        var count: [DelaunayTriangulator.Edge: Int] = [:]
        for t in triangles {
            for e in [DelaunayTriangulator.Edge(t.a, t.b), DelaunayTriangulator.Edge(t.b, t.c), DelaunayTriangulator.Edge(t.c, t.a)] { count[e, default: 0] += 1 }
        }
        return count.filter { $0.value == 1 }.map { ($0.key.i, $0.key.j) }
    }

    public var elevationRange: ClosedRange<Double>? {
        guard let first = vertices.first else { return nil }
        var lo = first.z, hi = first.z
        for v in vertices { lo = min(lo, v.z); hi = max(hi, v.z) }
        return lo...hi
    }

    /// Statistics shown on the Civil 3D surface properties "Statistics" tab.
    public struct Statistics: Sendable {
        public var pointCount: Int
        public var triangleCount: Int
        public var minimumElevation: Double
        public var maximumElevation: Double
        public var meanElevation: Double
        public var area2D: Double
        public var area3D: Double
        public var minimumTriangleArea: Double
        public var maximumTriangleArea: Double
        public var maximumTriangleLength: Double
    }

    public func statistics() -> Statistics? {
        guard !vertices.isEmpty else { return nil }
        var area2D = 0.0, area3D = 0.0, minA = Double.infinity, maxA = 0.0, maxLen = 0.0
        for t in triangles {
            let p0 = vertices[t.a], p1 = vertices[t.b], p2 = vertices[t.c]
            let a2 = abs((p1.x - p0.x) * (p2.y - p0.y) - (p2.x - p0.x) * (p1.y - p0.y)) / 2
            area2D += a2
            minA = min(minA, a2); maxA = max(maxA, a2)
            let ux = p1.x - p0.x, uy = p1.y - p0.y, uz = p1.z - p0.z
            let vx = p2.x - p0.x, vy = p2.y - p0.y, vz = p2.z - p0.z
            let cx = uy * vz - uz * vy, cy = uz * vx - ux * vz, cz = ux * vy - uy * vx
            area3D += (cx * cx + cy * cy + cz * cz).squareRoot() / 2
            maxLen = max(maxLen, p0.plan.distance(to: p1.plan), p1.plan.distance(to: p2.plan), p2.plan.distance(to: p0.plan))
        }
        let zs = vertices.map(\.z)
        return Statistics(
            pointCount: vertices.count,
            triangleCount: triangles.count,
            minimumElevation: zs.min() ?? 0,
            maximumElevation: zs.max() ?? 0,
            meanElevation: zs.reduce(0, +) / Double(zs.count),
            area2D: area2D,
            area3D: area3D,
            minimumTriangleArea: triangles.isEmpty ? 0 : minA,
            maximumTriangleArea: maxA,
            maximumTriangleLength: maxLen
        )
    }
}

extension TinSurface: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        vertices = try c.decodeIfPresent([Point3D].self, forKey: .vertices) ?? []
        triangles = try c.decodeIfPresent([TinTriangle].self, forKey: .triangles) ?? []
        definition = try c.decodeIfPresent([SurfaceDefinitionItem].self, forKey: .definition) ?? []
        if definition.isEmpty, let g = try c.decodeIfPresent(UUID.self, forKey: .sourcePointGroupID) { definition = [.pointGroup(g)] }
        majorContourInterval = try c.decodeIfPresent(Double.self, forKey: .majorContourInterval) ?? 5
        minorContourInterval = try c.decodeIfPresent(Double.self, forKey: .minorContourInterval) ?? 1
        maximumTriangleLength = try c.decodeIfPresent(Double.self, forKey: .maximumTriangleLength)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(name, forKey: .name); try c.encode(description, forKey: .description)
        try c.encode(vertices, forKey: .vertices); try c.encode(triangles, forKey: .triangles)
        try c.encode(definition, forKey: .definition)
        try c.encode(majorContourInterval, forKey: .majorContourInterval); try c.encode(minorContourInterval, forKey: .minorContourInterval)
        try c.encodeIfPresent(maximumTriangleLength, forKey: .maximumTriangleLength)
    }
}
