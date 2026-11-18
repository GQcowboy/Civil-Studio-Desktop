import Foundation

// What goes with the pavement itself: control joints, reinforcement, and curbs and thickened edges.

/// What the reinforcement of a hardscape comes to.
public struct ReinforcementTakeoff: Sendable {
    public var kind: Reinforcement.Kind
    /// "#4 at 18 in each way", "6x6 W1.4xW1.4", "Fibre at 1.5 lb/yd³".
    public var summary: String
    /// Mesh: the area to cover (every mat), and the sheets that takes with their laps.
    public var meshArea = 0.0
    public var sheets = 0
    /// Rebar: bars placed, their length with laps, the stock bars to buy, and the weight placed.
    public var bars = 0
    public var barLength = 0.0
    public var stockBars = 0
    public var stockLength = 0.0
    /// Pounds or kilograms: bars placed, or fibre.
    public var weight = 0.0
    /// The bars, as lines at mid-depth of the concrete, for drawing.
    public var lines: [(Point3D, Point3D)] = []
}

/// A curb or thickened edge worked out along its line.
/// What a hardscape's expansion joints take: the joints, the filler, the void cap and the sealant.
public struct ExpansionTakeoff: Sendable {
    public var spec: ExpansionJointSpec
    /// How many joints there are (each line across the paving, however many pieces islands cut it into).
    public var joints = 0
    /// Their length in plan.
    public var length = 0.0
    /// The length filler and void cap come in, and how many lengths of each.
    public var stockLength = 0.0
    public var fillerPieces = 0
    public var voidCapLength = 0.0
    public var voidCapPieces = 0
    /// The length sealed, and the tubes that takes at the tube's length of joint per tube.
    public var sealantLength = 0.0
    public var tubes = 0

    /// Lengths to buy for a run of joint: whole stock lengths, offcuts used.
    public static func pieces(_ length: Double, stock: Double) -> Int { length > 1e-9 && stock > 1e-9 ? Int((length / stock - 1e-9).rounded(.up)) : 0 }
    /// Tubes for a length of joint.
    public static func tubes(_ length: Double, coverage: Double) -> Int { length > 1e-9 && coverage > 1e-9 ? Int((length / coverage - 1e-9).rounded(.up)) : 0 }
}

public struct CurbRun: Identifiable, Sendable {
    public var id: UUID
    public var section: CurbSection
    /// The line it follows, at finish grade, and whether that closes.
    public var path: [Point3D]
    public var closed: Bool
    /// +1 when the section stands to the right of the path's direction, -1 to the left.
    public var side: Double
    /// Length along the slope.
    public var length: Double
    /// Section area (for a thickened edge, what hangs below the slab).
    public var area: Double
    public var volume: Double { area * length }
    /// The solid, swept along the path with mitred corners.
    public var mesh: HardscapeBuilder.Mesh?
    public var onPerimeter: Bool
    /// The section as it is swept: offset from the path (positive on the section's side) and height above
    /// the finish surface.
    public var profile: [(offset: Double, z: Double)] = []
    /// Where the pavement-side edge of the section is, as an offset from the path: nothing for a curb that
    /// stands beyond the line it follows, minus its width for one that stands inside the perimeter, so that
    /// its back is on the perimeter and the perimeter stays the border.
    public var shift = 0.0
    public var inside: Bool { shift < 0 }

    /// The edge of the section against the pavement (a curb's face, or the lip of a gutter), and its back.
    public var facePath: [Point3D] { offsetPath(shift) }
    public var backPath: [Point3D] { offsetPath(shift + section.outsideWidth) }
    /// Curb and gutter: the line of the curb's face, where the pan ends.
    public var gutterPath: [Point3D] { offsetPath(shift + section.gutterWidth) }

    /// The solid made a hair larger all round (`by`, in drawing units), for drawing: where a face of it lies
    /// in the same plane as a face of the pavement, the curb's is the one seen.
    public func solid(inflatedBy e: Double) -> HardscapeBuilder.Mesh? {
        guard profile.count >= 3, e > 0 else { return mesh }
        let cx = profile.map(\.offset).reduce(0, +) / Double(profile.count), cz = profile.map(\.z).reduce(0, +) / Double(profile.count)
        let grown = profile.map { (offset: $0.offset + ($0.offset >= cx ? e : -e), z: $0.z + ($0.z >= cz ? e : -e)) }
        return HardscapeBuilder.sweep(grown, along: path, closed: closed, side: side)
    }

    public func tons(_ u: QuantityUnits) -> Double? { u.tons(volume, unitWeight: section.unitWeight) }
    public func cost(_ u: QuantityUnits) -> Double? { section.unitCost.map { $0 * u.volume(volume) } }

    /// The path moved sideways by `offset` (positive away from the pavement), with mitred corners.
    public func offsetPath(_ offset: Double) -> [Point3D] {
        let normals = HardscapeBuilder.mitres(path.map(\.plan), closed: closed)
        return zip(path, normals).map { p, n in Point3D(x: p.x + n.dx * side * offset, y: p.y + n.dy * side * offset, z: p.z) }
    }
}

extension HardscapeBuilder {
    /// The right-hand normal at each vertex of a path, lengthened at corners so that offset edges stay
    /// parallel to the path (a mitre), up to three times.
    static func mitres(_ pts: [Point2D], closed: Bool) -> [Vector2D] {
        let n = pts.count
        guard n >= 2 else { return pts.map { _ in Vector2D(dx: 0, dy: 0) } }
        func right(_ a: Point2D, _ b: Point2D) -> Vector2D? {
            let v = b - a
            guard v.length > 1e-12 else { return nil }
            return Vector2D(dx: v.dy / v.length, dy: -v.dx / v.length)
        }
        var out: [Vector2D] = []
        for i in 0..<n {
            let before: Vector2D? = (i > 0 || closed) ? right(pts[(i - 1 + n) % n], pts[i]) : nil
            let after: Vector2D? = (i < n - 1 || closed) ? right(pts[i], pts[(i + 1) % n]) : nil
            switch (before, after) {
            case (let a?, let b?):
                let sum = Vector2D(dx: a.dx + b.dx, dy: a.dy + b.dy)
                guard sum.length > 1e-9 else { out.append(a); continue }
                let unit = sum.normalized
                let scale = min(3, 1 / max(unit.dot(a), 1e-6))
                out.append(Vector2D(dx: unit.dx * scale, dy: unit.dy * scale))
            case (let a?, nil): out.append(a)
            case (nil, let b?): out.append(b)
            default: out.append(Vector2D(dx: 0, dy: 0))
            }
        }
        return out
    }

    /// A section cut down to what lies on the pavement's side of the path (offsets of zero or less) between
    /// two depths below the finish surface.
    static func clip(_ profile: [(offset: Double, z: Double)], top: Double, bottom: Double) -> [(offset: Double, z: Double)] {
        typealias P = (offset: Double, z: Double)
        func cut(_ pts: [P], _ inside: (P) -> Double) -> [P] {
            var out: [P] = []
            for i in pts.indices {
                let a = pts[i], b = pts[(i + 1) % pts.count], da = inside(a), db = inside(b)
                if da >= 0 { out.append(a) }
                if (da > 0 && db < 0) || (da < 0 && db > 0) { let t = da / (da - db); out.append((a.offset + (b.offset - a.offset) * t, a.z + (b.z - a.z) * t)) }
            }
            return out
        }
        var pts = cut(profile) { -$0.offset }
        if pts.count >= 3 { pts = cut(pts) { -top - $0.z } }
        if pts.count >= 3 { pts = cut(pts) { $0.z + bottom } }
        return pts.count >= 3 ? pts : []
    }

    /// Lines across a polygon with holes, in two directions at right angles: `positions` says where they
    /// sit across the polygon's extent in each direction. Each line is cut to what lies inside.
    static func gridLines(_ rings: [[Point2D]], angle: Double, positions: (_ across: Bool, _ low: Double, _ high: Double) -> [Double]) -> [[(Point2D, Point2D)]] {
        let c = cos(angle), s = sin(angle)
        func local(_ p: Point2D) -> (u: Double, v: Double) { (p.x * c + p.y * s, -p.x * s + p.y * c) }
        func world(_ u: Double, _ v: Double) -> Point2D { Point2D(x: u * c - v * s, y: u * s + v * c) }
        let locals = rings.map { $0.map(local) }
        var out: [[(Point2D, Point2D)]] = []
        for along in [true, false] {
            // `along`: lines of constant u, running in v.
            func fixed(_ p: (u: Double, v: Double)) -> Double { along ? p.u : p.v }
            func free(_ p: (u: Double, v: Double)) -> Double { along ? p.v : p.u }
            let all = locals.flatMap { $0 }.map(fixed)
            guard let low = all.min(), let high = all.max(), high - low > 1e-9 else { out.append([]); continue }
            var segments: [(Point2D, Point2D)] = []
            for at in positions(along, low, high) {
                var cuts: [Double] = []
                for ring in locals {
                    for i in ring.indices {
                        let a = ring[i], b = ring[(i + 1) % ring.count]
                        let fa = fixed(a), fb = fixed(b)
                        // Half-open, so a line through a vertex counts it once.
                        guard (fa <= at && fb > at) || (fb <= at && fa > at) else { continue }
                        cuts.append(free(a) + (free(b) - free(a)) * (at - fa) / (fb - fa))
                    }
                }
                cuts.sort()
                var k = 0
                while k + 1 < cuts.count {
                    if cuts[k + 1] - cuts[k] > 1e-9 {
                        segments.append(along ? (world(at, cuts[k]), world(at, cuts[k + 1])) : (world(cuts[k], at), world(cuts[k + 1], at)))
                    }
                    k += 2
                }
            }
            out.append(segments)
        }
        return out
    }

    /// The direction of the longest edge of a ring: joints and bars run with it and square to it.
    static func mainDirection(_ ring: [Point2D]) -> Double {
        var best = 0.0, angle = 0.0
        for i in ring.indices {
            let v = ring[(i + 1) % ring.count] - ring[i]
            if v.length > best { best = v.length; angle = atan2(v.dy, v.dx) }
        }
        return angle
    }

    /// A section swept along a path: a closed solid with mitred corners.
    static func sweep(_ profile: [(offset: Double, z: Double)], along path: [Point3D], closed: Bool, side: Double) -> Mesh? {
        let m = profile.count, n = path.count
        guard m >= 3, n >= 2 else { return nil }
        let normals = mitres(path.map(\.plan), closed: closed)
        var vertices: [Point3D] = []
        vertices.reserveCapacity(n * m)
        for i in 0..<n {
            for q in profile {
                vertices.append(Point3D(x: path[i].x + normals[i].dx * side * q.offset, y: path[i].y + normals[i].dy * side * q.offset, z: path[i].z + q.z))
            }
        }
        var triangles: [TinTriangle] = []
        for i in 0..<(closed ? n : n - 1) {
            let next = (i + 1) % n
            for j in 0..<m {
                let k = (j + 1) % m
                let a = i * m + j, b = next * m + j, c = next * m + k, d = i * m + k
                triangles.append(TinTriangle(a, b, c)); triangles.append(TinTriangle(a, c, d))
            }
        }
        if !closed {
            // End caps from the section's own triangles.
            // The section as drawn (counter-clockwise, offset to the right, height up) faces back along the path.
            let flat = profile.map { Point2D(x: $0.offset, y: $0.z) }
            for (a, b, c) in PolygonGeometry.triangulate(flat) {
                let turn = (flat[b].x - flat[a].x) * (flat[c].y - flat[a].y) - (flat[b].y - flat[a].y) * (flat[c].x - flat[a].x)
                let (u, w) = turn >= 0 ? (b, c) : (c, b)
                triangles.append(TinTriangle(a, u, w))
                let base = (n - 1) * m
                triangles.append(TinTriangle(base + a, base + w, base + u))
            }
        }
        var mesh = Mesh(vertices: vertices, triangles: triangles)
        // Whichever way the section and the side run, the faces end up pointing outward.
        if mesh.volume < 0 { mesh.triangles = mesh.triangles.map { TinTriangle($0.a, $0.c, $0.b) } }
        return mesh
    }

    /// Joints, reinforcement and curbs of a hardscape whose surface is already built.
    static func details(_ m: inout Model, edgePaths: [UUID: (points: [Point3D], closed: Bool)], metric: Bool) {
        let h = m.hardscape
        let plans = m.rings.map { $0.map(\.plan) }
        guard let outer = plans.first, outer.count >= 3 else { return }
        let angle = mainDirection(outer)
        let concrete = h.section.concreteThickness
        let finish = SurfaceQuery(surface: m.finishSurface(unit: metric ? .meter : .foot))
        func lifted(_ p: Point2D, down: Double = 0) -> Point3D { Point3D(x: p.x, y: p.y, z: (finish.elevation(at: p) ?? m.ring.first?.z ?? 0) - down) }

        /// Where evenly spaced lines go between two ends so that nothing between them is wider than `spacing`.
        func evenly(_ low: Double, _ high: Double, _ spacing: Double) -> [Double] {
            let panels = max(1, Int(((high - low) / spacing - 1e-9).rounded(.up)))
            return panels > 1 ? (1..<panels).map { low + (high - low) * Double($0) / Double(panels) } : []
        }

        // Expansion joints: evenly spaced, across the length, along it, or both. Control joints then divide
        // what lies between them, so the two never fall on the same line.
        var expansionAt: [Bool: [Double]] = [:]
        if let e = h.expansionJoints {
            if e.spacing > 1e-6 {
                var t = ExpansionTakeoff(spec: e)
                let grid = gridLines(plans, angle: angle) { across, low, high in
                    guard e.direction == .both || (e.direction == .across) == across else { return [] }
                    let at = evenly(low, high, e.spacing)
                    expansionAt[across] = at
                    return at
                }
                for (a, b) in grid.flatMap({ $0 }) {
                    m.expansionLines.append((lifted(a), lifted(b)))
                    t.length += a.distance(to: b)
                }
                t.joints = expansionAt.values.reduce(0) { $0 + $1.count }
                t.stockLength = ExpansionJointSpec.stockLength(metric: metric)
                t.fillerPieces = ExpansionTakeoff.pieces(t.length, stock: t.stockLength)
                if e.voidCap { t.voidCapLength = t.length; t.voidCapPieces = ExpansionTakeoff.pieces(t.length, stock: t.stockLength) }
                if e.sealant { t.sealantLength = t.length; t.tubes = ExpansionTakeoff.tubes(t.length, coverage: e.tube.coverage) }
                m.expansion = t
                if t.joints == 0 { m.warnings.append("The expansion joint spacing is wider than the slab, so there are none.") }
                if e.sealant, e.tube.coverage <= 1e-9 { m.warnings.append("\(e.tube.name) has no length of joint per tube, so no tubes are counted.") }
                if concrete > 0, e.size.depth > concrete + 1e-9 { m.warnings.append("The expansion joint filler (\(e.size.name)) is deeper than the concrete.") }
            }
            if !h.section.isConcrete { m.warnings.append("Expansion joints are set, but the surface course is not concrete.") }
        }

        // Control joints: the fewest evenly spaced lines each way that keep panels within the spacing.
        if let j = h.joints {
            if j.spacing > 1e-6 {
                let grid = gridLines(plans, angle: angle) { across, low, high in
                    let stops = [low] + (expansionAt[across] ?? []) + [high]
                    return zip(stops, stops.dropFirst()).flatMap { evenly($0, $1, j.spacing) }
                }
                for (a, b) in grid.flatMap({ $0 }) {
                    m.jointLines.append((lifted(a), lifted(b)))
                    m.jointLength += a.distance(to: b)
                }
            }
            if j.isolation { m.isolationLength = m.perimeter + m.islandPerimeter }
            if !h.section.isConcrete { m.warnings.append("Joints are set, but the surface course is not concrete.") }
        }

        // Reinforcement of the concrete.
        if let r = h.reinforcement {
            let small = metric ? 1000.0 : 12.0, smallUnit = metric ? "mm" : "in"
            switch r.kind {
            case .mesh:
                var t = ReinforcementTakeoff(kind: .mesh, summary: r.mesh + (r.layers > 1 ? ", \(r.layers) mats" : ""))
                t.meshArea = m.planArea * Double(max(r.layers, 1))
                let net = max(r.sheetLength - r.meshLap, 1e-6) * max(r.sheetWidth - r.meshLap, 1e-6)
                t.sheets = Int((t.meshArea / net - 1e-9).rounded(.up))
                m.reinforcement = t
            case .rebar:
                let size = RebarSize.table(metric: metric).first { $0.name == r.bar } ?? RebarSize.table(metric: metric)[0]
                var t = ReinforcementTakeoff(kind: .rebar, summary: String(format: "%@ at %g %@ each way", size.name, (r.barSpacing * small * 100).rounded() / 100, smallUnit) + (r.layers > 1 ? ", \(r.layers) mats" : ""))
                let lap = 40 * size.diameter
                var pieces: [Double] = []
                if r.barSpacing > 1e-6 {
                    let grid = gridLines(plans, angle: angle) { _, low, high in
                        var at: [Double] = [], x = low + r.cover
                        while x <= high - r.cover + 1e-9 { at.append(x); x += r.barSpacing }
                        return at
                    }
                    for (a, b) in grid.flatMap({ $0 }) {
                        // Held back from the edge at both ends.
                        let whole = a.distance(to: b), bar = whole - 2 * r.cover
                        guard bar > 1e-6 else { continue }
                        let u = (b - a).normalized
                        let s = Point2D(x: a.x + u.dx * r.cover, y: a.y + u.dy * r.cover), e = Point2D(x: b.x - u.dx * r.cover, y: b.y - u.dy * r.cover)
                        for _ in 0..<max(r.layers, 1) {
                            t.bars += 1
                            // A bar longer than stock is lapped: whole stock bars and a last piece.
                            if bar <= r.barStock + 1e-9 || r.barStock <= lap { pieces.append(bar); t.barLength += bar } else {
                                let count = Int(((bar - lap) / (r.barStock - lap) - 1e-9).rounded(.up))
                                let total = bar + Double(count - 1) * lap
                                t.barLength += total
                                for _ in 0..<(count - 1) { pieces.append(r.barStock) }
                                pieces.append(total - Double(count - 1) * r.barStock)
                            }
                        }
                        t.lines.append((lifted(s, down: concrete / 2), lifted(e, down: concrete / 2)))
                    }
                }
                let plan = CutOptimizer.plan(pieces: pieces.filter { $0 <= r.barStock + 1e-9 }, stock: [r.barStock], kerf: 0)
                t.stockBars = plan.boards.count + pieces.filter { $0 > r.barStock + 1e-9 }.count
                t.stockLength = r.barStock
                t.weight = t.barLength * size.weight
                m.reinforcement = t
            case .fibre:
                let q = QuantityUnits(metric ? .meter : .foot)
                let volume = m.layers.filter { $0.layer.material == .concrete }.reduce(0) { $0 + q.volume($1.volume) }
                var t = ReinforcementTakeoff(kind: .fibre, summary: String(format: "Fibre at %g %@ per %@", r.fibreDosage, metric ? "kg" : "lb", q.volumeLabel))
                t.weight = volume * r.fibreDosage
                m.reinforcement = t
            }
            if !h.section.isConcrete { m.warnings.append("Reinforcement is set, but the surface course is not concrete.") }
        }

        // Curbs and thickened edges.
        for e in h.edges {
            var path: [Point3D], closed: Bool, side = 1.0
            if e.line == nil { path = m.ring; closed = true } else if let p = edgePaths[e.id] {
                path = p.points; closed = p.closed
                if closed, path.count > 1, path.first!.plan.distance(to: path.last!.plan) <= 1e-9 { path.removeLast() }
                side = e.flip ? -1 : 1
            } else { continue }
            guard path.count >= 2 else { continue }
            // A thickened edge hangs below the concrete (below the whole section when there is no concrete).
            let slab = concrete > 0 ? concrete : h.section.totalThickness
            var profile = e.section.profile(slab: slab)
            // Round the perimeter a curb stands inside it, its back on the perimeter, so the perimeter is the
            // border of the work (flipped, it stands beyond it). Along another line it stands beside the line.
            let shift = e.line == nil && !e.flip && e.section.kind != .thickenedEdge ? -e.section.outsideWidth : 0
            if shift != 0 { profile = profile.map { (offset: $0.offset + shift, z: $0.z) } }
            var length = 0.0
            for i in 0..<(closed ? path.count : path.count - 1) {
                let a = path[i], b = path[(i + 1) % path.count], d = a.plan.distance(to: b.plan)
                length += (d * d + (b.z - a.z) * (b.z - a.z)).squareRoot()
            }
            if e.section.kind == .thickenedEdge, profile.isEmpty {
                m.warnings.append("\(e.section.name) is no deeper than the pavement, so it adds nothing.")
            }
            // Round the perimeter, an edge half as wide as the slab meets itself in the middle.
            if e.section.kind == .thickenedEdge, e.line == nil, !profile.isEmpty, let box = Bounds2D(points: outer) {
                let reach = e.section.insideWidth(slab: slab)
                if reach * 2 >= min(box.width, box.height) - 1e-9 {
                    m.warnings.append("\(e.section.name) reaches in as far as the middle of the slab, so it thickens all of it. Give it a smaller width.")
                }
            }
            m.curbs.append(CurbRun(id: e.id, section: e.section, path: path, closed: closed, side: side, length: length, area: e.section.area(slab: slab),
                                   mesh: sweep(profile, along: path, closed: closed, side: side), onPerimeter: e.line == nil, profile: profile, shift: shift))
            // What stands inside the perimeter takes the place of the courses it passes through: a curb's
            // width of the slab and base, a thickened edge's share of the base.
            if e.line == nil {
                for i in m.layers.indices {
                    let part = clip(profile, top: m.layers[i].top, bottom: m.layers[i].bottom)
                    guard part.count >= 3, let solid = sweep(part, along: path, closed: closed, side: side) else { continue }
                    let taken = min(abs(solid.volume), m.layers[i].volume)
                    m.layers[i].volume -= taken; m.layers[i].displaced += taken
                }
            }
        }
    }
}
