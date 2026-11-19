import Foundation

/// A half-space of drawing space: the points p with normal · p ≤ offset.
public struct HalfSpace: Codable, Hashable, Sendable {
    public var normal: Point3D
    public var offset: Double

    public init(normal: Point3D, offset: Double) { self.normal = normal; self.offset = offset }

    /// The half-space bounded by the plane through `point` whose outward
    /// (excluded) side is `outward`.
    public static func through(_ point: Point3D, outward n: Point3D) -> HalfSpace {
        HalfSpace(normal: n, offset: n.x * point.x + n.y * point.y + n.z * point.z)
    }

    public func contains(_ p: Point3D) -> Bool { normal.x * p.x + normal.y * p.y + normal.z * p.z <= offset + 1e-9 }
}

/// A piece of a point cloud chosen in a view: an ordered list of convex
/// volumes (each a set of half-spaces), each adding points to the selection
/// or taking them away; a point belongs when the last piece containing it
/// adds. Plan windows and polygons become vertical prisms (optionally between
/// two elevations); 3D windows and lassos become pyramids from the eye
/// through the screen shape. Crops and classification regions carry a volume
/// to apply the same shape permanently, and the renderer evaluates the planes
/// per point on the GPU.
public struct PointCloudVolume: Codable, Hashable, Sendable {
    public struct Piece: Codable, Hashable, Sendable {
        public var planes: [HalfSpace]
        public var subtract: Bool
        /// The plan polygon the piece came from, for drawing; nil for a view pyramid.
        public var footprint: [Point2D]?

        public init(planes: [HalfSpace], subtract: Bool = false, footprint: [Point2D]? = nil) {
            self.planes = planes; self.subtract = subtract; self.footprint = footprint
        }

        public func contains(_ p: Point3D) -> Bool { !planes.isEmpty && planes.allSatisfy { $0.contains(p) } }
    }

    public var pieces: [Piece]

    public init(pieces: [Piece] = []) { self.pieces = pieces }

    public var isEmpty: Bool { pieces.isEmpty }
    public var planeCount: Int { pieces.reduce(0) { $0 + $1.planes.count } }

    public func contains(_ p: Point3D) -> Bool {
        var inside = false
        for piece in pieces where piece.contains(p) { inside = !piece.subtract }
        return inside
    }

    /// Plan extents of the added pieces; nil when any of them is a pyramid (unbounded in plan).
    public var bounds: Bounds2D? {
        var b: Bounds2D? = nil
        for piece in pieces where !piece.subtract {
            guard let f = piece.footprint, let fb = Bounds2D(points: f) else { return nil }
            b = Bounds2D.union(b, fb)
        }
        return b
    }

    /// The distinct plan outlines of the pieces, for drawing.
    public var footprints: [[Point2D]] {
        var out: [[Point2D]] = []
        for piece in pieces { if let f = piece.footprint, !out.contains(f) { out.append(f) } }
        return out
    }

    /// Appends another volume's pieces, all as subtractions when `subtracting`.
    public mutating func append(_ other: PointCloudVolume, subtracting: Bool = false) {
        for var piece in other.pieces { if subtracting { piece.subtract = true }; pieces.append(piece) }
    }

    /// The volume moved in space: each bounding plane goes with it, exactly. (For a move that only shifts
    /// and turns; one that stretches would need the planes' normals put back to unit length, which this does.)
    public func moved(by t: Transform3D) -> PointCloudVolume {
        guard let back = t.inverse else { return self }
        var out = self
        for i in out.pieces.indices {
            out.pieces[i].planes = pieces[i].planes.map { h in
                // n · x ≤ d with x = back(x'): (backᵀ n) · x' ≤ d − n · back.offset.
                let m = back.matrix, n = h.normal
                var n2 = Point3D(x: m[0] * n.x + m[3] * n.y + m[6] * n.z, y: m[1] * n.x + m[4] * n.y + m[7] * n.z, z: m[2] * n.x + m[5] * n.y + m[8] * n.z)
                var d = h.offset - (n.x * back.offset.x + n.y * back.offset.y + n.z * back.offset.z)
                let l = (n2.x * n2.x + n2.y * n2.y + n2.z * n2.z).squareRoot()
                if l > 1e-15 { n2 = Point3D(x: n2.x / l, y: n2.y / l, z: n2.z / l); d /= l }
                return HalfSpace(normal: n2, offset: d)
            }
            if let f = pieces[i].footprint {
                // The outline drawn in plan follows a level move; a tilted piece has no plan outline to speak of.
                if t.isLevel { let plan = t.planPart(about: Point3D(x: f.first?.x ?? 0, y: f.first?.y ?? 0, z: 0)); out.pieces[i].footprint = f.map { plan.apply($0) } }
                else { out.pieces[i].footprint = nil }
            }
        }
        return out
    }

    // MARK: Builders

    /// Whether a plan polygon turns one way at every corner.
    static func isConvex(_ v: [Point2D]) -> Bool {
        guard v.count >= 3 else { return false }
        var sign = 0.0
        for i in 0..<v.count {
            let a = v[i], b = v[(i + 1) % v.count], c = v[(i + 2) % v.count]
            let cross = (b - a).cross(c - b)
            if abs(cross) < 1e-12 { continue }
            if sign == 0 { sign = cross } else if (cross > 0) != (sign > 0) { return false }
        }
        return sign != 0
    }

    /// Strips a repeated closing vertex.
    static func opened(_ v: [Point2D]) -> [Point2D] {
        var p = v
        while p.count > 1, let f = p.first, let l = p.last, f.distance(to: l) < 1e-9 { p.removeLast() }
        return p
    }

    /// The vertical prism over a plan polygon, between two elevations when
    /// given (nil = open). A concave polygon is split into triangles.
    public static func prism(_ polygon: [Point2D], minZ: Double? = nil, maxZ: Double? = nil, subtract: Bool = false) -> PointCloudVolume {
        let poly = opened(polygon)
        guard poly.count >= 3, abs(PolygonGeometry.signedArea(poly)) > 1e-12 else { return PointCloudVolume() }
        var zPlanes: [HalfSpace] = []
        if let z = minZ { zPlanes.append(HalfSpace(normal: Point3D(x: 0, y: 0, z: -1), offset: -z)) }
        if let z = maxZ { zPlanes.append(HalfSpace(normal: Point3D(x: 0, y: 0, z: 1), offset: z)) }
        func piece(_ tri: [Point2D]) -> Piece? {
            guard abs(PolygonGeometry.signedArea(tri)) > 1e-12 else { return nil }
            var planes: [HalfSpace] = []
            for i in 0..<tri.count {
                let a = tri[i], b = tri[(i + 1) % tri.count], c = tri[(i + 2) % tri.count]
                let d = b - a
                let len = d.length
                guard len > 1e-12 else { return nil }
                var n = Point3D(x: d.dy / len, y: -d.dx / len, z: 0)
                // The other corners must lie on the kept side.
                if n.x * (c.x - a.x) + n.y * (c.y - a.y) > 0 { n = Point3D(x: -n.x, y: -n.y, z: 0) }
                planes.append(HalfSpace.through(Point3D(x: a.x, y: a.y, z: 0), outward: n))
            }
            return Piece(planes: planes + zPlanes, subtract: subtract, footprint: poly)
        }
        if isConvex(poly), let p = piece(poly) { return PointCloudVolume(pieces: [p]) }
        let pieces = PolygonGeometry.triangulate(poly).compactMap { piece([poly[$0.0], poly[$0.1], poly[$0.2]]) }
        return PointCloudVolume(pieces: pieces)
    }

    /// Everything seen through a shape from a viewpoint: the pyramid with
    /// `apex` at the eye and the planar `base` (the shape's corners carried
    /// out to the far plane, in order), from `near` units in front of the
    /// apex. A concave base is split into triangles.
    public static func pyramid(apex: Point3D, base: [Point3D], near: Double = 0, subtract: Bool = false) -> PointCloudVolume {
        typealias V = SIMD3<Double>
        func v(_ p: Point3D) -> V { V(p.x, p.y, p.z) }
        func dot(_ a: V, _ b: V) -> Double { (a * b).sum() }
        func cross(_ a: V, _ b: V) -> V { V(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x) }
        func unit(_ a: V) -> V? { let l = dot(a, a).squareRoot(); return l > 1e-12 ? a / l : nil }
        guard base.count >= 3 else { return PointCloudVolume() }
        let a = v(apex)
        let bs = base.map(v)
        let centre = bs.reduce(V(repeating: 0), +) / Double(bs.count)
        guard let dir = unit(centre - a) else { return PointCloudVolume() }
        let e0 = bs[1] - bs[0]
        guard let u = unit(e0 - dir * dot(e0, dir)) else { return PointCloudVolume() }
        let w = cross(dir, u)
        // The base flattened in its own plane, for convexity and triangulation.
        let flat = bs.map { Point2D(x: dot($0 - centre, u), y: dot($0 - centre, w)) }
        guard abs(PolygonGeometry.signedArea(flat)) > 1e-12 else { return PointCloudVolume() }
        func piece(_ idx: [Int]) -> Piece? {
            guard abs(PolygonGeometry.signedArea(idx.map { flat[$0] })) > 1e-12 else { return nil }
            var planes: [HalfSpace] = []
            for i in 0..<idx.count {
                let p0 = bs[idx[i]], p1 = bs[idx[(i + 1) % idx.count]], p2 = bs[idx[(i + 2) % idx.count]]
                guard var n = unit(cross(p1 - p0, a - p0)) else { return nil }
                if dot(n, p2 - p0) > 0 { n = -n }
                planes.append(HalfSpace(normal: Point3D(x: n.x, y: n.y, z: n.z), offset: dot(n, p0)))
            }
            // In front of the eye: (p − apex) · dir ≥ near.
            planes.append(HalfSpace(normal: Point3D(x: -dir.x, y: -dir.y, z: -dir.z), offset: -(dot(dir, a) + near)))
            return Piece(planes: planes, subtract: subtract, footprint: nil)
        }
        if isConvex(flat), let p = piece(Array(0..<bs.count)) { return PointCloudVolume(pieces: [p]) }
        let pieces = PolygonGeometry.triangulate(flat).compactMap { piece([$0.0, $0.1, $0.2]) }
        return PointCloudVolume(pieces: pieces)
    }
}
