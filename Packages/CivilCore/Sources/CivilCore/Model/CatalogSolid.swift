import Foundation

/// One solid of a catalog part's own shape: a bend is an elbow with a bell at each end, a gate valve a body,
/// a bonnet and a stem. Coordinates are in the part's axes (x to its front, y to the left, z up) from its
/// origin, in the catalog's length unit.
public struct CatalogSolid: Hashable, Codable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        /// A round bar or tube from `p` to `q`.
        case cylinder
        /// A box between the corners `p` (least) and `q` (most); with a wall, an open-topped shell.
        case box
        /// A round bar or tube that tapers from `radius` at `p` to `endRadius` at `q`.
        case cone
        /// A tube bent about the line through `p` along `axis`, starting with its centre at `q` and turning
        /// through `angle` degrees (counter-clockwise looking down the axis).
        case elbow
    }

    public var kind: Kind
    public var p: Point3D
    public var q: Point3D
    public var axis: Point3D
    public var angle: Double
    /// Outside radius.
    public var radius: Double
    public var endRadius: Double
    /// Wall thickness of a hollow solid; 0 is solid.
    public var wall: Double
    public var material: String
    /// Measured from the rim (finished grade) even in a part that sits on the pipe: the barrel and nozzles
    /// of a hydrant whose shoe is on the lateral, the head of an indicator post over its valve.
    public var atRim: Bool

    public init(kind: Kind, p: Point3D, q: Point3D, axis: Point3D = Point3D(x: 0, y: 0, z: 1), angle: Double = 0, radius: Double = 0, endRadius: Double = 0, wall: Double = 0, material: String = "", atRim: Bool = false) {
        self.kind = kind
        self.p = p
        self.q = q
        self.axis = axis
        self.angle = angle
        self.radius = radius
        self.endRadius = endRadius
        self.wall = wall
        self.material = material
        self.atRim = atRim
    }

    public static func cylinder(from p: Point3D, to q: Point3D, radius: Double, wall: Double = 0, material: String = "") -> CatalogSolid {
        CatalogSolid(kind: .cylinder, p: p, q: q, radius: radius, wall: wall, material: material)
    }

    public static func box(min p: Point3D, max q: Point3D, wall: Double = 0, material: String = "") -> CatalogSolid {
        CatalogSolid(kind: .box, p: p, q: q, wall: wall, material: material)
    }

    public static func cone(from p: Point3D, to q: Point3D, radius: Double, endRadius: Double, wall: Double = 0, material: String = "") -> CatalogSolid {
        CatalogSolid(kind: .cone, p: p, q: q, radius: radius, endRadius: endRadius, wall: wall, material: material)
    }

    public static func elbow(about p: Point3D, axis: Point3D, start q: Point3D, angle: Double, radius: Double, wall: Double = 0, material: String = "") -> CatalogSolid {
        CatalogSolid(kind: .elbow, p: p, q: q, axis: axis, angle: angle, radius: radius, wall: wall, material: material)
    }

    private enum CodingKeys: String, CodingKey { case kind, p, q, axis, angle, radius, endRadius, wall, material, atRim }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(Kind.self, forKey: .kind)
        p = try c.decode(Point3D.self, forKey: .p)
        q = try c.decode(Point3D.self, forKey: .q)
        axis = try c.decodeIfPresent(Point3D.self, forKey: .axis) ?? Point3D(x: 0, y: 0, z: 1)
        angle = try c.decodeIfPresent(Double.self, forKey: .angle) ?? 0
        radius = try c.decodeIfPresent(Double.self, forKey: .radius) ?? 0
        endRadius = try c.decodeIfPresent(Double.self, forKey: .endRadius) ?? 0
        wall = try c.decodeIfPresent(Double.self, forKey: .wall) ?? 0
        material = try c.decodeIfPresent(String.self, forKey: .material) ?? ""
        atRim = try c.decodeIfPresent(Bool.self, forKey: .atRim) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind); try c.encode(p, forKey: .p); try c.encode(q, forKey: .q)
        if kind == .elbow { try c.encode(axis, forKey: .axis); try c.encode(angle, forKey: .angle) }
        if kind != .box { try c.encode(radius, forKey: .radius) }
        if kind == .cone { try c.encode(endRadius, forKey: .endRadius) }
        if wall != 0 { try c.encode(wall, forKey: .wall) }
        if !material.isEmpty { try c.encode(material, forKey: .material) }
        if atRim { try c.encode(atRim, forKey: .atRim) }
    }

    /// Every length multiplied by `k` (a catalog in inches loaded into a drawing in feet).
    public func scaled(by k: Double) -> CatalogSolid {
        var s = self
        s.p = Point3D(x: p.x * k, y: p.y * k, z: p.z * k)
        s.q = Point3D(x: q.x * k, y: q.y * k, z: q.z * k)
        s.radius *= k; s.endRadius *= k; s.wall *= k
        return s
    }

    /// The centre line of an elbow as points, `step` degrees apart at most.
    public func elbowPath(step: Double = 7.5) -> [Point3D] {
        let n = max(Int((abs(angle) / step).rounded(.up)), 1)
        let l = (axis.x * axis.x + axis.y * axis.y + axis.z * axis.z).squareRoot()
        guard l > 1e-12 else { return [q] }
        let k = (axis.x / l, axis.y / l, axis.z / l)
        let v = (q.x - p.x, q.y - p.y, q.z - p.z)
        return (0...n).map { i in
            // Rodrigues' rotation of the start about the axis.
            let t = angle * Double(i) / Double(n) * .pi / 180
            let c = cos(t), s = sin(t)
            let cross = (k.1 * v.2 - k.2 * v.1, k.2 * v.0 - k.0 * v.2, k.0 * v.1 - k.1 * v.0)
            let dot = k.0 * v.0 + k.1 * v.1 + k.2 * v.2
            return Point3D(x: p.x + v.0 * c + cross.0 * s + k.0 * dot * (1 - c),
                           y: p.y + v.1 * c + cross.1 * s + k.1 * dot * (1 - c),
                           z: p.z + v.2 * c + cross.2 * s + k.2 * dot * (1 - c))
        }
    }

    /// A box that holds the solid (a little generous for a cylinder off the axes).
    public var bounds: (min: Point3D, max: Point3D) {
        switch kind {
        case .box:
            return (Point3D(x: min(p.x, q.x), y: min(p.y, q.y), z: min(p.z, q.z)), Point3D(x: max(p.x, q.x), y: max(p.y, q.y), z: max(p.z, q.z)))
        case .cylinder, .cone, .elbow:
            let pts = kind == .elbow ? elbowPath() : [p, q]
            let r = max(radius, endRadius)
            // Along its own axis a bar is no wider than its ends; across it, its radius.
            var along = (0.0, 0.0, 0.0)
            if kind != .elbow {
                let d = (q.x - p.x, q.y - p.y, q.z - p.z)
                let l = (d.0 * d.0 + d.1 * d.1 + d.2 * d.2).squareRoot()
                if l > 1e-12 { along = (abs(d.0) / l, abs(d.1) / l, abs(d.2) / l) }
            }
            func across(_ a: Double) -> Double { r * (1 - a * a).squareRoot() }
            let rx = kind == .elbow ? r : across(along.0), ry = kind == .elbow ? r : across(along.1), rz = kind == .elbow ? r : across(along.2)
            return (Point3D(x: pts.map(\.x).min()! - rx, y: pts.map(\.y).min()! - ry, z: pts.map(\.z).min()! - rz),
                    Point3D(x: pts.map(\.x).max()! + rx, y: pts.map(\.y).max()! + ry, z: pts.map(\.z).max()! + rz))
        }
    }

    public static func bounds(_ solids: [CatalogSolid]) -> (min: Point3D, max: Point3D)? {
        guard let first = solids.first else { return nil }
        var b = first.bounds
        for s in solids.dropFirst() {
            let o = s.bounds
            b = (Point3D(x: Swift.min(b.min.x, o.min.x), y: Swift.min(b.min.y, o.min.y), z: Swift.min(b.min.z, o.min.z)),
                 Point3D(x: Swift.max(b.max.x, o.max.x), y: Swift.max(b.max.y, o.max.y), z: Swift.max(b.max.z, o.max.z)))
        }
        return b
    }
}

public extension StructureType {
    /// The rotation, in degrees, that lines this part's ports up best with the pipes that meet it: a bend
    /// turned to follow the run whichever way it turns, a tee with its branch on the lateral, a hydrant
    /// facing away from its lead. `directions` are the bearings of the pipes leaving the part (degrees
    /// counter-clockwise from east). Nil when the part has no ports or no pipe meets it.
    func rotation(fitting directions: [Double]) -> Double? {
        guard !ports.isEmpty, !directions.isEmpty else { return nil }
        func apart(_ a: Double, _ b: Double) -> Double { abs((a - b + 540).truncatingRemainder(dividingBy: 360) - 180) }
        var best: (rotation: Double, miss: Double)? = nil
        // Some pipe lies exactly on some port: try each pairing and keep the one the rest fit best.
        for d in directions {
            for p in ports {
                let turn = (d - p.angle + 720).truncatingRemainder(dividingBy: 360)
                var free = ports.map(\.angle)
                var miss = 0.0
                for other in directions {
                    guard let i = free.indices.min(by: { apart(other, turn + free[$0]) < apart(other, turn + free[$1]) }) else { miss += 180; continue }
                    miss += apart(other, turn + free[i])
                    free.remove(at: i)
                }
                if best == nil || miss < best!.miss - 1e-9 { best = (turn, miss) }
            }
        }
        return best.map { $0.rotation > 180 ? $0.rotation - 360 : $0.rotation }
    }
}
