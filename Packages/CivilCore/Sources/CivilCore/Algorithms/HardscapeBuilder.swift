import Foundation

/// Works a hardscape out from its superlines: the finish surface is a triangulation of the perimeter with
/// the grade breaks held as triangle edges, every course of the pavement section is that surface dropped
/// straight down by the courses above it, and the solid of a course is the prism between its top and
/// bottom with vertical sides along the perimeter.
public enum HardscapeBuilder {
    /// One course and how much of it there is.
    public struct LayerQuantity: Identifiable, Sendable {
        public var id: UUID { layer.id }
        public var layer: PavementLayer
        /// How far below the finish surface the top of the course is.
        public var top: Double
        /// Drawing units cubed: plan area times thickness (thickness is measured straight down), less what
        /// curbs and thickened edges inside the perimeter take the place of.
        public var volume: Double
        /// How much of the course a curb or thickened edge inside the perimeter stands in the place of.
        public var displaced = 0.0
        public var bottom: Double { top + max(layer.thickness, 0) }
        public func tons(_ u: QuantityUnits) -> Double? { u.tons(volume, unitWeight: layer.unitWeight) }
        public func cost(_ u: QuantityUnits) -> Double? { layer.unitCost.map { $0 * u.volume(volume) } }
    }

    /// A closed triangle mesh, faces wound counter-clockwise seen from outside.
    public struct Mesh: Sendable {
        public var vertices: [Point3D]
        public var triangles: [TinTriangle]

        /// The volume enclosed (positive when the faces point outward).
        public var volume: Double {
            var v = 0.0
            for t in triangles {
                let a = vertices[t.a], b = vertices[t.b], c = vertices[t.c]
                v += a.x * (b.y * c.z - b.z * c.y) - a.y * (b.x * c.z - b.z * c.x) + a.z * (b.x * c.y - b.y * c.x)
            }
            return v / 6
        }
    }

    public struct Model: Sendable {
        public var hardscape: Hardscape
        /// The perimeter, counter-clockwise, open (the last point joins the first), with a point added
        /// wherever a grade break meets an edge.
        public var ring: [Point3D] = []
        /// The perimeter and then each island, the islands clockwise, so that outside the pavement is always
        /// to the right of an edge.
        public var rings: [[Point3D]] = []
        /// The length of the islands' edges in plan.
        public var islandPerimeter = 0.0
        /// Control joints, as lines at finish grade, and their length; the isolation joint's length.
        public var jointLines: [(Point3D, Point3D)] = []
        public var jointLength = 0.0
        public var isolationLength = 0.0
        /// Expansion joints, as lines at the finish surface, and what they take.
        public var expansionLines: [(Point3D, Point3D)] = []
        public var expansion: ExpansionTakeoff?
        public var reinforcement: ReinforcementTakeoff?
        public var curbs: [CurbRun] = []
        /// The finish surface: vertices at finish grade, triangles counter-clockwise in plan.
        public var vertices: [Point3D] = []
        public var triangles: [TinTriangle] = []
        /// Grade break segments inside the perimeter, and how many of them became triangle edges.
        public var breakSegments = 0
        public var enforcedSegments = 0
        public var planArea = 0.0
        /// Area along the slope.
        public var surfaceArea = 0.0
        /// Perimeter length in plan, and along the slope.
        public var perimeter = 0.0
        public var perimeter3D = 0.0
        public var layers: [LayerQuantity] = []
        /// The flattest and steepest triangle, in percent.
        public var slopeRange: ClosedRange<Double>?
        public var warnings: [String] = []

        public var isValid: Bool { !triangles.isEmpty }
        public var totalVolume: Double { layers.reduce(0) { $0 + $1.volume } }
        public var elevationRange: ClosedRange<Double>? {
            guard let lo = vertices.map(\.z).min(), let hi = vertices.map(\.z).max() else { return nil }
            return lo...hi
        }
        public var bounds: Bounds2D? { Bounds2D(points: ring.map(\.plan)) }

        /// The finish surface dropped by `depth`, as a surface of the drawing.
        public func surface(depth: Double, id: UUID, name: String, description: String, unit: LinearUnit) -> TinSurface {
            TinSurface(id: id, name: name, description: description, vertices: vertices.map { Point3D(x: $0.x, y: $0.y, z: $0.z - depth) }, triangles: triangles,
                       majorContourInterval: unit.defaultMajorContourInterval, minorContourInterval: unit.defaultMinorContourInterval)
        }

        /// One of the hardscape's levels as a surface of the drawing: the finish surface dropped to it.
        public func surface(_ level: HardscapeLevel, unit: LinearUnit) -> TinSurface {
            surface(depth: level.depth(in: hardscape.section), id: hardscape.surfaceID(level), name: hardscape.surfaceName(level),
                    description: "Hardscape \(level.label.lowercased()): \(level.meaning)", unit: unit)
        }
        public func finishSurface(unit: LinearUnit) -> TinSurface { surface(.finishSurface, unit: unit) }
        public func finishGradeSurface(unit: LinearUnit) -> TinSurface { surface(.finishGrade, unit: unit) }
        public func subgradeSurface(unit: LinearUnit) -> TinSurface { surface(.subgrade, unit: unit) }
        /// The surfaces the hardscape lists, from the top down.
        public func listedSurfaces(unit: LinearUnit) -> [TinSurface] { isValid ? hardscape.listedLevels.map { surface($0, unit: unit) } : [] }

        /// The solid between two depths below the finish surface: top, bottom and vertical sides.
        public func solid(top: Double, bottom: Double) -> Mesh {
            let n = vertices.count
            var v = vertices.map { Point3D(x: $0.x, y: $0.y, z: $0.z - top) }
            v += vertices.map { Point3D(x: $0.x, y: $0.y, z: $0.z - bottom) }
            var t: [TinTriangle] = []
            t.reserveCapacity(triangles.count * 2 + ring.count * 2)
            for tri in triangles { t.append(tri) }
            for tri in triangles { t.append(TinTriangle(tri.a + n, tri.c + n, tri.b + n)) }
            var index: [Point2D: Int] = [:]
            for (i, p) in vertices.enumerated() { index[p.plan] = i }
            for ring in rings {
                for i in ring.indices {
                    guard let a = index[ring[i].plan], let b = index[ring[(i + 1) % ring.count].plan], a != b else { continue }
                    // The perimeter runs counter-clockwise and islands clockwise, so outside is to the right of each edge.
                    t.append(TinTriangle(a + n, b + n, b))
                    t.append(TinTriangle(a + n, b, a))
                }
            }
            return Mesh(vertices: v, triangles: t)
        }

        /// The solid of one course.
        public func solid(of q: LayerQuantity) -> Mesh { solid(top: q.top, bottom: q.bottom) }
    }

    /// The model of a hardscape of a drawing; with its superlines gone it comes back empty with a warning.
    public static func build(_ h: Hardscape, project p: Project) -> Model {
        guard let line = p.site(id: h.perimeter.site)?.featureLine(id: h.perimeter.line) else {
            var m = Model(hardscape: h)
            m.warnings = ["The perimeter superline no longer exists."]
            return m
        }
        var breaks: [[Point3D]] = []
        var missing = 0
        for r in h.gradeBreaks {
            guard let fl = p.site(id: r.site)?.featureLine(id: r.line), fl.points.count >= 2 else { missing += 1; continue }
            var pts = fl.points
            if fl.closed, let f = pts.first { pts.append(f) }
            breaks.append(pts)
        }
        var islands: [[Point3D]] = []
        for r in h.islands {
            guard let fl = p.site(id: r.site)?.featureLine(id: r.line), fl.points.count >= 3 else { missing += 1; continue }
            islands.append(fl.points)
        }
        // The lines the curbs follow: another superline, or the perimeter itself.
        var paths: [UUID: (points: [Point3D], closed: Bool)] = [:]
        var lost = 0
        for e in h.edges {
            guard let r = e.line else { continue }
            if let fl = p.site(id: r.site)?.featureLine(id: r.line), fl.points.count >= 2 { paths[e.id] = (fl.points, fl.closed) } else { lost += 1 }
        }
        var m = build(h, perimeter: line.points, gradeBreaks: breaks, islands: islands, edgePaths: paths, metric: p.linearUnit.isMetric)
        if !line.closed { m.warnings.insert("The perimeter superline \(line.name) is open: it is closed from its last point to its first.", at: 0) }
        if missing > 0 { m.warnings.append("\(missing) grade break or island superline(s) no longer exist.") }
        if lost > 0 { m.warnings.append("\(lost) curb superline(s) no longer exist.") }
        return m
    }

    /// A ring without a closing point or repeats; nil with fewer than three points or no area.
    static func tidyRing(_ points: [Point3D], clockwise: Bool) -> [Point3D]? {
        var ring: [Point3D] = []
        for q in points where ring.last.map({ $0.plan.distance(to: q.plan) > 1e-9 }) ?? true { ring.append(q) }
        if ring.count > 1, ring.first!.plan.distance(to: ring.last!.plan) <= 1e-9 { ring.removeLast() }
        guard ring.count >= 3 else { return nil }
        let signed = PolygonGeometry.signedArea(ring.map(\.plan))
        guard abs(signed) > 1e-9 else { return nil }
        if (signed < 0) != clockwise { ring.reverse() }
        return ring
    }

    /// The model from the points themselves: the perimeter, the grade breaks, the islands cut out of it, and
    /// the lines the hardscape's curbs follow (by the curb's id; a curb without one follows the perimeter).
    public static func build(_ h: Hardscape, perimeter: [Point3D], gradeBreaks: [[Point3D]], islands: [[Point3D]] = [], edgePaths: [UUID: (points: [Point3D], closed: Bool)] = [:], metric: Bool = false) -> Model {
        var m = Model(hardscape: h)
        // The ring: no closing point, no repeats, counter-clockwise.
        var ring: [Point3D] = []
        for q in perimeter where ring.last.map({ $0.plan.distance(to: q.plan) > 1e-9 }) ?? true { ring.append(q) }
        if ring.count > 1, ring.first!.plan.distance(to: ring.last!.plan) <= 1e-9 { ring.removeLast() }
        guard ring.count >= 3 else { m.warnings.append("The perimeter needs at least three points."); return m }
        if PolygonGeometry.signedArea(ring.map(\.plan)) < 0 { ring.reverse() }
        let plan = ring.map(\.plan)
        guard PolygonGeometry.area(plan) > 1e-9 else { m.warnings.append("The perimeter encloses no area."); return m }
        let n = ring.count
        let size = Bounds2D(points: plan).map { max($0.width, $0.height) } ?? 1
        let snap = max(size * 1e-7, 1e-6)
        if selfIntersects(plan) { m.warnings.append("The perimeter crosses itself: areas and volumes are not reliable.") }

        // Islands: closed rings wholly inside the perimeter and clear of each other, clockwise.
        var holes: [[Point3D]] = []
        var refused = 0
        for raw in islands {
            guard let hole = tidyRing(raw, clockwise: true) else { refused += 1; continue }
            let hp = hole.map(\.plan)
            var inside = hp.allSatisfy { PolygonGeometry.contains(plan, $0) && PolygonGeometry.distance(from: $0, toPolyline: plan, closed: true) > snap }
            if inside {
                outer: for i in hp.indices {
                    let a = hp[i], b = hp[(i + 1) % hp.count]
                    for j in 0..<n where ConstrainedEdges.cross(a, b, plan[j], plan[(j + 1) % n]) { inside = false; break outer }
                    for other in holes {
                        let op = other.map(\.plan)
                        for k in op.indices where ConstrainedEdges.cross(a, b, op[k], op[(k + 1) % op.count]) { inside = false; break outer }
                        if PolygonGeometry.contains(op, a) { inside = false; break outer }
                    }
                }
            }
            if inside { holes.append(hole) } else { refused += 1 }
        }
        if refused > 0 { m.warnings.append("\(refused) island(s) are not closed rings wholly inside the perimeter and clear of each other: they are left in the pavement.") }
        let bases: [[Point3D]] = [ring] + holes
        let basePlans = bases.map { $0.map(\.plan) }
        func inPavement(_ q: Point2D) -> Bool {
            guard PolygonGeometry.contains(plan, q) else { return false }
            for hp in basePlans.dropFirst() where PolygonGeometry.contains(hp, q) { return false }
            return true
        }
        func edgeDistance(_ q: Point2D) -> Double { basePlans.map { PolygonGeometry.distance(from: q, toPolyline: $0, closed: true) }.min() ?? .infinity }

        // Grade breaks, cut to the inside of the perimeter. A point of a break that lands on a perimeter
        // vertex takes that vertex (the perimeter rules its own corners); one that lands on an edge puts a
        // point on the edge at the break's elevation.
        struct EdgeKey: Hashable { var ring: Int; var edge: Int }
        var onEdge: [EdgeKey: [(t: Double, p: Point3D)]] = [:]
        var mismatch = 0.0
        func settle(_ q: Point3D) -> Point3D {
            for base in bases {
                for v in base where v.plan.distance(to: q.plan) <= snap {
                    mismatch = max(mismatch, abs(v.z - q.z))
                    return v
                }
            }
            for (ri, bp) in basePlans.enumerated() {
                for i in bp.indices {
                    let a = bp[i], b = bp[(i + 1) % bp.count]
                    let len2 = (b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y)
                    guard len2 > 0 else { continue }
                    let t = ((q.x - a.x) * (b.x - a.x) + (q.y - a.y) * (b.y - a.y)) / len2
                    guard t > 0, t < 1 else { continue }
                    let foot = Point2D(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                    if foot.distance(to: q.plan) <= snap {
                        let on = Point3D(x: foot.x, y: foot.y, z: q.z)
                        let key = EdgeKey(ring: ri, edge: i)
                        if let known = onEdge[key]?.first(where: { abs($0.t - t) <= 1e-9 }) { return known.p }
                        onEdge[key, default: []].append((t, on))
                        return on
                    }
                }
            }
            return q
        }
        var segments: [(Point3D, Point3D)] = []
        for line in gradeBreaks where line.count >= 2 {
            for k in 1..<line.count {
                let a = line[k - 1], c = line[k]
                guard a.plan.distance(to: c.plan) > 1e-9 else { continue }
                // Where the segment crosses the perimeter or an island.
                var ts: [Double] = [0, 1]
                for bp in basePlans {
                    for i in bp.indices {
                        if let t = crossing(a.plan, c.plan, bp[i], bp[(i + 1) % bp.count]) { ts.append(t) }
                    }
                }
                ts.sort()
                for j in 1..<ts.count where ts[j] - ts[j - 1] > 1e-9 {
                    let t0 = ts[j - 1], t1 = ts[j], mid = (t0 + t1) / 2
                    let middle = Point2D(x: a.x + (c.x - a.x) * mid, y: a.y + (c.y - a.y) * mid)
                    guard inPavement(middle), edgeDistance(middle) > snap else { continue }
                    func at(_ t: Double) -> Point3D { Point3D(x: a.x + (c.x - a.x) * t, y: a.y + (c.y - a.y) * t, z: a.z + (c.z - a.z) * t) }
                    let u = settle(at(t0)), w = settle(at(t1))
                    if u.plan.distance(to: w.plan) > 1e-9 { segments.append((u, w)) }
                }
            }
        }
        if mismatch > 0.005 { m.warnings.append(String(format: "A grade break meets a perimeter or island corner at a different elevation (by up to %.3f): the corner's elevation is used there.", mismatch)) }

        // The rings with the points the breaks put on their edges.
        var fulls: [[Point3D]] = []
        for (ri, base) in bases.enumerated() {
            var full: [Point3D] = []
            for i in base.indices {
                full.append(base[i])
                for e in (onEdge[EdgeKey(ring: ri, edge: i)] ?? []).sorted(by: { $0.t < $1.t }) { full.append(e.p) }
            }
            fulls.append(full)
        }
        let full = fulls[0]
        m.ring = full
        m.rings = fulls
        let fullPlans = fulls.map { $0.map(\.plan) }
        let fullPlan = fullPlans[0]

        // Triangulate: break points first, rings last, so a ring's elevation stands where they coincide.
        var points: [Point3D] = []
        for (u, w) in segments { points.append(u); points.append(w) }
        for f in fulls { points += f }
        let r = DelaunayTriangulator.triangulate(points)
        var tris = r.triangles
        var index: [Point2D: Int] = [:]
        for (i, v) in r.vertices.enumerated() { index[v.plan] = i }
        var constraints: [(Int, Int)] = []
        for f in fulls {
            for i in f.indices {
                if let s = index[f[i].plan], let e = index[f[(i + 1) % f.count].plan], s != e { constraints.append((s, e)) }
            }
        }
        let ringConstraints = constraints.count
        for (u, w) in segments { if let s = index[u.plan], let e = index[w.plan], s != e { constraints.append((s, e)) } }
        let outcome = ConstrainedEdges.enforce(constraints, vertices: r.vertices.map(\.plan), triangles: &tris)
        m.breakSegments = constraints.count - ringConstraints
        m.enforcedSegments = max(0, m.breakSegments - outcome.failed)
        if outcome.failed > 0 { m.warnings.append("\(outcome.failed) perimeter or grade break segment(s) could not be held as triangle edges.") }

        // Keep what is inside, wound counter-clockwise.
        var kept: [TinTriangle] = []
        var area = 0.0, sloped = 0.0, flattest = Double.infinity, steepest = 0.0
        for t in tris {
            let a = r.vertices[t.a], b = r.vertices[t.b], c = r.vertices[t.c]
            let centre = Point2D(x: (a.x + b.x + c.x) / 3, y: (a.y + b.y + c.y) / 3)
            guard PolygonGeometry.contains(fullPlan, centre), !fullPlans.dropFirst().contains(where: { PolygonGeometry.contains($0, centre) }) else { continue }
            let cross = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
            guard abs(cross) > 1e-12 else { continue }
            kept.append(cross > 0 ? t : TinTriangle(t.a, t.c, t.b))
            let nx = (b.y - a.y) * (c.z - a.z) - (b.z - a.z) * (c.y - a.y)
            let ny = (b.z - a.z) * (c.x - a.x) - (b.x - a.x) * (c.z - a.z)
            area += abs(cross) / 2
            sloped += (nx * nx + ny * ny + cross * cross).squareRoot() / 2
            let slope = (nx * nx + ny * ny).squareRoot() / abs(cross) * 100
            flattest = min(flattest, slope); steepest = max(steepest, slope)
        }
        m.vertices = r.vertices
        m.triangles = kept
        m.planArea = area
        m.surfaceArea = sloped
        if !kept.isEmpty { m.slopeRange = flattest...steepest }
        let polygon = PolygonGeometry.area(fullPlan) - fullPlans.dropFirst().reduce(0) { $0 + PolygonGeometry.area($1) }
        if kept.isEmpty { m.warnings.append("The perimeter could not be triangulated.") }
        else if abs(area - polygon) > polygon * 1e-4 { m.warnings.append(String(format: "The triangulation covers %.1f%% of the perimeter.", area / polygon * 100)) }
        for i in full.indices {
            let a = full[i], b = full[(i + 1) % full.count]
            let d = a.plan.distance(to: b.plan)
            m.perimeter += d
            m.perimeter3D += (d * d + (b.z - a.z) * (b.z - a.z)).squareRoot()
        }
        var depth = 0.0
        for l in h.section.layers {
            m.layers.append(LayerQuantity(layer: l, top: depth, volume: area * max(l.thickness, 0)))
            depth += max(l.thickness, 0)
        }
        if h.section.layers.isEmpty { m.warnings.append("The pavement section has no courses.") }
        for f in fulls.dropFirst() {
            for i in f.indices { m.islandPerimeter += f[i].plan.distance(to: f[(i + 1) % f.count].plan) }
        }
        if m.isValid { details(&m, edgePaths: edgePaths, metric: metric) }
        return m
    }

    /// Where segment a–b properly crosses c–d, as the share of the way from a to b; nil when they do not cross.
    static func crossing(_ a: Point2D, _ b: Point2D, _ c: Point2D, _ d: Point2D) -> Double? {
        let rx = b.x - a.x, ry = b.y - a.y, sx = d.x - c.x, sy = d.y - c.y
        let den = rx * sy - ry * sx
        guard abs(den) > 1e-14 else { return nil }
        let t = ((c.x - a.x) * sy - (c.y - a.y) * sx) / den
        let u = ((c.x - a.x) * ry - (c.y - a.y) * rx) / den
        guard t > 1e-9, t < 1 - 1e-9, u >= 0, u <= 1 else { return nil }
        return t
    }

    static func selfIntersects(_ v: [Point2D]) -> Bool {
        let n = v.count
        guard n >= 4, n <= 4000 else { return false }
        for i in 0..<n {
            let a = v[i], b = v[(i + 1) % n]
            guard i + 2 < n else { continue }
            for j in (i + 2)..<n where !(i == 0 && j == n - 1) {
                if ConstrainedEdges.cross(a, b, v[j], v[(j + 1) % n]) { return true }
            }
        }
        return false
    }
}

public extension Project {
    func hardscape(id: UUID?) -> Hardscape? { hardscapes.first { $0.id == id } }

    /// The hardscapes a superline belongs to, as perimeter or grade break.
    func hardscapes(using line: UUID) -> [Hardscape] {
        hardscapes.filter { $0.perimeter.line == line || $0.gradeBreaks.contains { $0.line == line } }
    }
}
