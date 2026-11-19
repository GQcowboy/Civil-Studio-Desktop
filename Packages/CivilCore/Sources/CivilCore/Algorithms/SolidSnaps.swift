import Foundation
import simd

// What a part offers the cursor. A slab or a curb has corners; a manhole barrel, a cone, a bend or a hydrant
// nozzle has none, and the corners of the facets it happens to be drawn with mean nothing. What a round part
// has is what defines it: the centre of the circle at each end, the four points round that circle, the
// circle itself, and for a bend the point where its two centre lines meet. Those are exact, worked out from
// the part's own dimensions, and they are what gets measured to: the middle of a structure, the top of a
// cone, the face of a nozzle, the spring line and the crown of a barrel.

public struct SolidSnaps: Sendable {
    public enum Mode: Sendable, Equatable { case endpoint, midpoint, center, quadrant, intersection }

    /// A point to snap to.
    public struct Spot: Sendable {
        public var point: Point3D
        public var mode: Mode
        public var label: String
        public init(point: Point3D, mode: Mode, label: String) { self.point = point; self.mode = mode; self.label = label }
    }

    /// A circle to slide along (Nearest): the points `centre + cos t · u + sin t · v`.
    public struct Circle: Sendable {
        public var centre: Point3D
        public var u: Point3D
        public var v: Point3D
        public var label: String
        public var radius: Double { (u.x * u.x + u.y * u.y + u.z * u.z).squareRoot() }
        public func point(at t: Double) -> Point3D {
            Point3D(x: centre.x + cos(t) * u.x + sin(t) * v.x, y: centre.y + cos(t) * u.y + sin(t) * v.y, z: centre.z + cos(t) * u.z + sin(t) * v.z)
        }
    }

    /// A straight edge to slide along (Nearest).
    public struct Edge: Sendable {
        public var a: Point3D
        public var b: Point3D
        public var label: String
    }

    public var spots: [Spot] = []
    public var circles: [Circle] = []
    public var edges: [Edge] = []

    public init() {}

    public var isEmpty: Bool { spots.isEmpty && circles.isEmpty && edges.isEmpty }

    public mutating func add(_ other: SolidSnaps) {
        spots += other.spots; circles += other.circles; edges += other.edges
    }

    /// The same features where the part stands: turned `degrees` counter-clockwise about the vertical and
    /// moved to `location`. Elevations are already the drawing's.
    public func placed(at location: Point2D, rotation degrees: Double) -> SolidSnaps {
        let a = degrees * .pi / 180, c = cos(a), s = sin(a)
        func turn(_ p: Point3D) -> Point3D { Point3D(x: p.x * c - p.y * s, y: p.x * s + p.y * c, z: p.z) }
        func move(_ p: Point3D) -> Point3D { let q = turn(p); return Point3D(x: q.x + location.x, y: q.y + location.y, z: q.z) }
        var out = SolidSnaps()
        out.spots = spots.map { Spot(point: move($0.point), mode: $0.mode, label: $0.label) }
        out.circles = circles.map { Circle(centre: move($0.centre), u: turn($0.u), v: turn($0.v), label: $0.label) }
        out.edges = edges.map { Edge(a: move($0.a), b: move($0.b), label: $0.label) }
        return out
    }

    /// One spot for each place and kind: where two pieces meet, the first one's name stands.
    public mutating func removeRepeats(within tol: Double = 1e-6) {
        var kept: [Spot] = []
        for s in spots where !kept.contains(where: { $0.mode == s.mode && abs($0.point.x - s.point.x) <= tol && abs($0.point.y - s.point.y) <= tol && abs($0.point.z - s.point.z) <= tol }) { kept.append(s) }
        spots = kept
    }

    // MARK: Pieces

    typealias V = SIMD3<Double>
    static func v(_ p: Point3D) -> V { V(p.x, p.y, p.z) }
    static func pt(_ a: V) -> Point3D { Point3D(x: a.x, y: a.y, z: a.z) }

    /// Two directions square to an axis and to each other. For an upright axis they are the part's front
    /// and left; for any other, level across it and up it, so the four points of a circle are the two
    /// spring lines, the crown and the invert.
    static func across(_ axis: V) -> (V, V) {
        let a = simd_normalize(axis)
        if abs(a.z) > 0.999 { return (V(1, 0, 0), V(0, 1, 0)) }
        let level = simd_normalize(simd_cross(a, V(0, 0, 1)))
        return (level, simd_normalize(simd_cross(level, a)))
    }

    /// A round end: its centre, and (when `full`) the circle and the four points round it.
    mutating func addRound(centre: V, axis: V, radius: Double, name: String, full: Bool, quadrants: Bool) {
        spots.append(Spot(point: Self.pt(centre), mode: .center, label: name + ", centre"))
        guard radius > 1e-9, simd_length(axis) > 1e-12 else { return }
        let (u, w) = Self.across(axis)
        if full { circles.append(Circle(centre: Self.pt(centre), u: Self.pt(u * radius), v: Self.pt(w * radius), label: name)) }
        guard quadrants else { return }
        for d in [u, w, -u, -w] { spots.append(Spot(point: Self.pt(centre + d * radius), mode: .quadrant, label: name + ", quadrant")) }
    }

    /// A box turned `degrees` about the vertical through its middle: its corners, the middles of its top
    /// and bottom edges, and its twelve edges.
    mutating func addBox(centre: Point2D, halfLength: Double, halfWidth: Double, top: Double, bottom: Double, rotation degrees: Double, name: String) {
        let a = degrees * .pi / 180, c = cos(a), s = sin(a)
        var corners: [Point3D] = []
        for z in [top, bottom] {
            for (sx, sy) in [(-1.0, -1.0), (1.0, -1.0), (1.0, 1.0), (-1.0, 1.0)] {
                let x = sx * halfLength, y = sy * halfWidth
                corners.append(Point3D(x: centre.x + x * c - y * s, y: centre.y + x * s + y * c, z: z))
            }
        }
        for p in corners { spots.append(Spot(point: p, mode: .endpoint, label: name + " corner")) }
        for i in 0..<4 {
            for (j, k) in [(i, (i + 1) % 4), (4 + i, 4 + (i + 1) % 4), (i, 4 + i)] {
                edges.append(Edge(a: corners[j], b: corners[k], label: name + " edge"))
                // The uprights at the corners are not offered a middle: halfway down a wall is no place anyone measures to.
                guard (j < 4) == (k < 4) else { continue }
                let p = corners[j], q = corners[k]
                spots.append(Spot(point: Point3D(x: (p.x + q.x) / 2, y: (p.y + q.y) / 2, z: (p.z + q.z) / 2), mode: .midpoint, label: name + " edge, middle"))
            }
        }
    }
}

extension CatalogSolid {
    /// Whether a point is in or on the solid (to within `tol`), the solid standing with its origin at `base`.
    /// Past an end face is outside, however close.
    func holds(_ point: SIMD3<Double>, base: SIMD3<Double>, tol: Double = 1e-9) -> Bool {
        typealias V = SIMD3<Double>
        let P = SolidSnaps.v(p) + base, Q = SolidSnaps.v(q) + base
        switch kind {
        case .box:
            let lo = simd_min(P, Q), hi = simd_max(P, Q)
            return point.x >= lo.x - tol && point.x <= hi.x + tol && point.y >= lo.y - tol && point.y <= hi.y + tol && point.z >= lo.z - tol && point.z <= hi.z + tol
        case .cylinder, .cone:
            let d = Q - P, l = simd_length(d)
            guard l > 1e-12 else { return false }
            let t = simd_dot(point - P, d) / l
            guard t >= -tol, t <= l + tol else { return false }
            let here = kind == .cone ? radius + (endRadius - radius) * max(0, min(1, t / l)) : radius
            return simd_length(point - (P + d * (t / l))) <= here + tol
        case .elbow:
            // Worked out from the bend itself, not from the straight pieces it is drawn with: how far round
            // the bend the point is, and how far from the centre line there. Before the start or beyond the
            // end is past an end face.
            let k = SolidSnaps.v(axis), kl = simd_length(k)
            guard kl > 1e-12 else { return false }
            let up = k / kl, centre = P
            let r0 = Q - centre, f0 = r0 - up * simd_dot(r0, up), bend = simd_length(f0)
            guard bend > 1e-12 else { return false }
            let r = point - centre, f = r - up * simd_dot(r, up)
            let rise = simd_dot(r, up) - simd_dot(r0, up)
            let sweep = abs(angle) * .pi / 180, slack = tol / bend
            var round = atan2(simd_dot(simd_cross(f0, f), up), simd_dot(f0, f)) * (angle >= 0 ? 1 : -1)
            if round < -slack { round += 2 * .pi }
            guard round <= sweep + slack else { return false }
            let off = simd_length(f) - bend
            return (off * off + rise * rise).squareRoot() <= radius + tol
        }
    }
}

extension StructureCatalog {
    /// Where a structure of this type can be snapped to, in its own axes (x to its front, y to its left)
    /// with the drawing's elevations: the stacked parts and the type's own shape.
    ///
    /// Round parts give the centre of every joint, with the circle there. The four points round a circle
    /// are offered only at the very top and the very bottom of the stack and at the open ends of a
    /// fitting, where they are the points measured to; at every joint of a tall manhole they would only
    /// crowd the centre. Boxes give their corners and edges.
    public func snaps(of type: StructureType, rim: Double, sump: Double) -> SolidSnaps {
        var out = SolidSnaps()
        let placed = stack(type, rim: rim, sump: sump)
        for (i, p) in placed.enumerated() {
            let part = p.part, name = part.name.isEmpty ? part.shape.rawValue : part.name
            let centre = SolidSnaps.V(p.placement.offsetX, p.placement.offsetY, 0)
            guard part.shape.isRound else {
                out.addBox(centre: Point2D(x: p.placement.offsetX, y: p.placement.offsetY), halfLength: part.length / 2, halfWidth: part.width / 2, top: p.top, bottom: p.bottom, rotation: p.placement.rotation, name: "Structure")
                continue
            }
            let up = SolidSnaps.V(0, 0, 1)
            let topRadius = part.shape == .cone ? part.topDiameter / 2 : part.length / 2, bottomRadius = part.length / 2
            // The top of a part is the bottom of the round one above it, on the same centre: counted there,
            // with this part's own circle added when it is a different size.
            var joint = false, sameSize = false
            if i > 0, placed[i - 1].part.shape.isRound, abs(placed[i - 1].placement.offsetX - p.placement.offsetX) < 1e-9, abs(placed[i - 1].placement.offsetY - p.placement.offsetY) < 1e-9 {
                joint = true
                sameSize = abs(placed[i - 1].part.length / 2 - topRadius) < 1e-9
            }
            let top = centre + up * p.top, bottom = centre + up * p.bottom
            if !joint {
                out.addRound(centre: top, axis: up, radius: topRadius, name: "Top of " + name, full: true, quadrants: i == 0)
            } else if !sameSize, topRadius > 1e-9 {
                out.circles.append(SolidSnaps.Circle(centre: SolidSnaps.pt(top), u: Point3D(x: topRadius, y: 0, z: 0), v: Point3D(x: 0, y: topRadius, z: 0), label: "Top of " + name))
            }
            out.addRound(centre: bottom, axis: up, radius: bottomRadius, name: "Bottom of " + name, full: true, quadrants: i == placed.count - 1)
        }

        // The type's own shape: a bend, a valve, a hydrant.
        let name = type.category.rawValue
        for (k, s) in type.solids.enumerated() {
            let base = SolidSnaps.V(0, 0, s.atRim ? rim : originElevation(of: type, rim: rim, sump: sump))
            func bases(_ o: CatalogSolid) -> SolidSnaps.V { SolidSnaps.V(0, 0, o.atRim ? rim : originElevation(of: type, rim: rim, sump: sump)) }
            /// An end is open when a hair beyond it, the way it faces, is outside every other piece of the
            /// part: the face of a bell is, the end of the barrel inside that bell is not. Of two open ends on
            /// one face (a barrel and the bell round it starting at the same place) the larger is the face.
            func open(_ point: SolidSnaps.V, facing out: SolidSnaps.V, radius: Double) -> Bool {
                let probe = point + simd_normalize(out) * max(radius, 1e-3) * 1e-4
                if type.solids.enumerated().contains(where: { j, o in j != k && o.holds(probe, base: bases(o)) }) { return false }
                return !type.solids.enumerated().contains { j, o in
                    guard j != k, o.kind == .cylinder || o.kind == .cone else { return false }
                    let b = bases(o)
                    return [(SolidSnaps.v(o.p) + b, o.radius), (SolidSnaps.v(o.q) + b, o.kind == .cone ? o.endRadius : o.radius)].contains { simd_length($0.0 - point) < 1e-9 && $0.1 > radius + 1e-9 }
                }
            }
            let P = SolidSnaps.v(s.p) + base, Q = SolidSnaps.v(s.q) + base
            switch s.kind {
            case .box:
                let lo = simd_min(P, Q), hi = simd_max(P, Q)
                out.addBox(centre: Point2D(x: (lo.x + hi.x) / 2, y: (lo.y + hi.y) / 2), halfLength: (hi.x - lo.x) / 2, halfWidth: (hi.y - lo.y) / 2, top: hi.z, bottom: lo.z, rotation: 0, name: name)
            case .cylinder, .cone:
                let axis = Q - P
                guard simd_length(axis) > 1e-12 else { continue }
                let upright = abs(simd_normalize(axis).z) > 0.999
                for (end, radius, other) in [(P, s.radius, Q), (Q, s.kind == .cone ? s.endRadius : s.radius, P)] {
                    let what = upright ? (end.z >= other.z ? "top" : "bottom") : "end"
                    let free = open(end, facing: end - other, radius: radius)
                    out.addRound(centre: end, axis: axis, radius: radius, name: "\(name) \(what)", full: free, quadrants: free)
                }
            case .elbow:
                let path = s.elbowPath(step: 5).map { SolidSnaps.v($0) + base }
                guard path.count >= 2, let last = path.last else { continue }
                let k3 = simd_normalize(SolidSnaps.v(s.axis)), centre = SolidSnaps.v(s.p) + base
                let turn: Double = s.angle >= 0 ? 1 : -1
                /// The way the bend's centre line is heading at a point of it.
                func heading(_ at: SolidSnaps.V) -> SolidSnaps.V? {
                    let r = at - centre, flat = r - k3 * simd_dot(r, k3)
                    guard simd_length(flat) > 1e-12 else { return nil }
                    return simd_normalize(simd_cross(k3, flat)) * turn
                }
                guard let t0 = heading(path[0]), let t1 = heading(last) else { continue }
                for (end, tangent, out3) in [(path[0], t0, -t0), (last, t1, t1)] {
                    let free = open(end, facing: out3, radius: s.radius)
                    out.addRound(centre: end, axis: tangent, radius: s.radius, name: "\(name) end", full: free, quadrants: free)
                }
                // Where the two straight centre lines either side of the bend meet: the point a bend is set out from.
                let r0 = path[0] - centre, bendRadius = simd_length(r0 - k3 * simd_dot(r0, k3)), sweep = abs(s.angle)
                if sweep > 1, sweep < 170 {
                    out.spots.append(SolidSnaps.Spot(point: SolidSnaps.pt(path[0] + t0 * (bendRadius * tan(sweep * .pi / 360))), mode: .intersection, label: "\(name), intersection"))
                }
            }
        }
        out.removeRepeats()
        return out
    }
}

/// Where a pipe passes through the outside of a structure.
public struct WallCrossing: Sendable {
    public var runID: UUID
    /// The point of the run's own line (its invert) at the outside face.
    public var invert: Point3D
}

extension PipeNetwork {
    /// Where each pipe that meets a structure passes through its outside face, on the pipe's own line (the
    /// invert). A structure that goes where the pipe goes (a fitting, a valve) has no wall to speak of
    /// and gives none; nor does a pipe too short to reach the face.
    public func wallCrossings(of s: NetworkStructure, catalog: StructureCatalog) -> [WallCrossing] {
        guard let type = catalog.type(id: s.structureTypeID), type.mount == .rim, !type.parts.isEmpty else { return [] }
        let f = catalog.footprint(of: type)
        guard f.length > 1e-9 else { return [] }
        let a = -s.rotation * .pi / 180, c = cos(a), sn = sin(a)
        var out: [WallCrossing] = []
        for r in runs {
            for (i, p) in r.points.enumerated() where p.plan.distance(to: s.location) <= PipeNetwork.connectionTolerance {
                for j in [i - 1, i + 1] where r.points.indices.contains(j) {
                    let q = r.points[j]
                    let dx = q.x - p.x, dy = q.y - p.y, run = (dx * dx + dy * dy).squareRoot()
                    guard run > 1e-9 else { continue }
                    // How far along the pipe the face is: the radius of a round structure, else where the
                    // pipe's line leaves the rectangle, in the structure's own axes.
                    var reach = f.length / 2
                    if !f.round {
                        let lx = abs(dx * c - dy * sn) / run, ly = abs(dx * sn + dy * c) / run
                        reach = min(lx > 1e-12 ? f.length / 2 / lx : .infinity, ly > 1e-12 ? f.width / 2 / ly : .infinity)
                    }
                    guard reach > 1e-9, reach < run - 1e-9 else { continue }
                    let t = reach / run
                    out.append(WallCrossing(runID: r.id, invert: Point3D(x: p.x + dx * t, y: p.y + dy * t, z: p.z + (q.z - p.z) * t)))
                }
            }
        }
        return out
    }
}
