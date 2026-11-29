import Foundation

/// Civil Studio calls Civil 3D's feature line a **superline**; the model type
/// keeps its Civil 3D name so LandXML and the grading code read naturally.
public typealias Superline = FeatureLine

/// The Elevation Editor operations (`AeccEditFeatureElevs`): stations,
/// grades ahead/back, raise/lower, flatten, insert/delete elevation points,
/// weeding and reversing.
public extension FeatureLine {
    /// Station (cumulative plan distance from the first vertex) of each vertex.
    func stations() -> [Double] {
        var out: [Double] = []
        var s = 0.0
        for i in points.indices {
            out.append(s)
            if i + 1 < points.count { s += points[i].plan.distance(to: points[i + 1].plan) }
        }
        return out
    }

    /// Where a point in plan falls on a superline.
    struct Location: Hashable, Sendable {
        /// The segment it is nearest: from this vertex to the next (to the first, on the closing one).
        public var segment: Int
        /// How far along that segment, 0 to 1.
        public var fraction: Double
        /// The point of the line there, at the elevation the line has there.
        public var point: Point3D
        public var station: Double
        /// How far off the line the point is, in plan.
        public var offset: Double
        /// The vertex nearest the point in plan.
        public var vertex: Int
        /// The grade of that segment, in percent; nil for one with no length.
        public var grade: Double?
    }

    /// The place on the line nearest a point in plan, with its station and elevation: what a cursor moved
    /// along the line reads out.
    func location(nearest p: Point2D) -> Location? {
        guard !points.isEmpty else { return nil }
        let vertex = points.indices.min { points[$0].plan.distance(to: p) < points[$1].plan.distance(to: p) }!
        guard points.count >= 2 else { return Location(segment: 0, fraction: 0, point: points[0], station: 0, offset: points[0].plan.distance(to: p), vertex: 0, grade: nil) }
        let starts = stations()
        var best: Location?
        for i in 0..<(closed && points.count >= 3 ? points.count : points.count - 1) {
            let a = points[i], b = points[(i + 1) % points.count]
            let ab = b.plan - a.plan, l2 = ab.dx * ab.dx + ab.dy * ab.dy
            let t = l2 > 1e-18 ? max(0, min(1, ((p.x - a.x) * ab.dx + (p.y - a.y) * ab.dy) / l2)) : 0
            let q = a.plan + ab * t
            let d = q.distance(to: p)
            if best == nil || d < best!.offset {
                let length = l2.squareRoot()
                best = Location(segment: i, fraction: t, point: Point3D(x: q.x, y: q.y, z: a.z + (b.z - a.z) * t), station: starts[i] + length * t, offset: d, vertex: vertex,
                                grade: length > 1e-9 ? (b.z - a.z) / length * 100 : nil)
            }
        }
        return best
    }

    /// Puts a vertex in at a place on the line (from `location(nearest:)`), at the elevation given or the
    /// one the line has there, and says which vertex it now is. On the stretch that closes a closed line
    /// it goes after the last vertex. Where the place is a vertex already, that vertex is the answer and
    /// nothing is added.
    mutating func insertVertex(at place: Location, elevation: Double? = nil) -> Int {
        guard place.segment < points.count else { return max(points.count - 1, 0) }
        let next = (place.segment + 1) % points.count
        for i in [place.segment, next] where points[i].plan.distance(to: place.point.plan) <= 1e-9 {
            if let z = elevation { points[i].z = z }
            return i
        }
        points.insert(Point3D(x: place.point.x, y: place.point.y, z: elevation ?? place.point.z), at: place.segment + 1)
        return place.segment + 1
    }

    /// Plan length of the segment starting at vertex `i` (wrapping when closed).
    func segmentLength(_ i: Int) -> Double? {
        guard i < points.count else { return nil }
        if i + 1 < points.count { return points[i].plan.distance(to: points[i + 1].plan) }
        return closed && points.count >= 3 ? points[i].plan.distance(to: points[0].plan) : nil
    }

    /// Grade (percent) from vertex `i` towards the next vertex.
    func gradeAhead(_ i: Int) -> Double? {
        guard let l = segmentLength(i), l > 1e-9 else { return nil }
        let next = (i + 1) % points.count
        return (points[next].z - points[i].z) / l * 100
    }

    /// Grade (percent) from the previous vertex into vertex `i`.
    func gradeBack(_ i: Int) -> Double? {
        let prev = i == 0 ? (closed && points.count >= 3 ? points.count - 1 : nil) : i - 1
        guard let p = prev, let l = segmentLength(p), l > 1e-9 else { return nil }
        return (points[i].z - points[p].z) / l * 100
    }

    /// Sets the grade ahead of vertex `i`, holding its elevation and moving the next vertex.
    mutating func setGradeAhead(_ i: Int, percent: Double) {
        guard let l = segmentLength(i) else { return }
        let next = (i + 1) % points.count
        points[next].z = points[i].z + l * percent / 100
    }

    /// Sets the grade back into vertex `i`, holding the previous vertex and moving this one.
    mutating func setGradeBack(_ i: Int, percent: Double) {
        let prev = i == 0 ? (closed && points.count >= 3 ? points.count - 1 : nil) : i - 1
        guard let p = prev, let l = segmentLength(p) else { return }
        points[i].z = points[p].z + l * percent / 100
    }

    mutating func raise(by delta: Double, rows: Set<Int>? = nil) {
        for i in points.indices where rows == nil || rows!.contains(i) { points[i].z += delta }
    }

    /// Flattens the selected rows (or all) to the first selected row's elevation.
    mutating func flatten(rows: Set<Int>? = nil) {
        let idx = (rows.map { Array($0).sorted() } ?? Array(points.indices))
        guard let first = idx.first else { return }
        let z = points[first].z
        for i in idx { points[i].z = z }
    }

    /// Sets a constant grade from the first to the last selected row (or whole line).
    mutating func flattenToConstantGrade(rows: Set<Int>? = nil) {
        let idx = (rows.map { Array($0).sorted() } ?? Array(points.indices))
        guard let a = idx.first, let b = idx.last, a < b else { return }
        let st = stations()
        let run = st[b] - st[a]
        guard run > 1e-9 else { return }
        let g = (points[b].z - points[a].z) / run
        for i in idx where i > a && i < b { points[i].z = points[a].z + (st[i] - st[a]) * g }
    }

    /// Inserts an elevation point at a station, interpolating plan position and elevation.
    @discardableResult
    mutating func insertElevationPoint(atStation s: Double) -> Int? {
        let st = stations()
        guard points.count >= 2, s > 1e-9, s < (st.last ?? 0) - 1e-9 else { return nil }
        guard let i = (0..<(points.count - 1)).first(where: { st[$0] <= s && s <= st[$0 + 1] }) else { return nil }
        let l = st[i + 1] - st[i]
        guard l > 1e-9 else { return nil }
        let t = (s - st[i]) / l
        let a = points[i], b = points[i + 1]
        points.insert(Point3D(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t, z: a.z + (b.z - a.z) * t), at: i + 1)
        return i + 1
    }

    /// Inserts an elevation point between vertex `i` and the next (midpoint).
    @discardableResult
    mutating func insertMidpoint(after i: Int) -> Int? {
        guard i < points.count, let l = segmentLength(i), l > 1e-9 else { return nil }
        let next = (i + 1) % points.count
        let a = points[i], b = points[next]
        let m = Point3D(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2, z: (a.z + b.z) / 2)
        points.insert(m, at: i + 1)
        return i + 1
    }

    /// Vertices where the grade changes (plus the ends): the "grade breaks".
    func gradeBreakIndices(tolerancePercent: Double = 0.01) -> [Int] {
        var out: [Int] = []
        for i in points.indices {
            if i == 0 || i == points.count - 1 { out.append(i); continue }
            if let a = gradeBack(i), let b = gradeAhead(i), abs(a - b) > tolerancePercent { out.append(i) }
        }
        return out
    }

    /// Weed Vertices: drops vertices closer than `distance` to the previous
    /// kept vertex, or whose removal leaves the line within `tolerance`
    /// (3D perpendicular distance), keeping the ends.
    mutating func weed(distance: Double, tolerance: Double) {
        guard points.count > 2 else { return }
        var kept: [Point3D] = [points[0]]
        for i in 1..<points.count {
            let p = points[i]
            let isLast = i == points.count - 1
            if !isLast, let last = kept.last, last.plan.distance(to: p.plan) < distance { continue }
            if !isLast, tolerance > 0, i + 1 < points.count, let last = kept.last {
                let next = points[i + 1]
                if FeatureLine.deviation(of: p, from: last, to: next) <= tolerance { continue }
            }
            kept.append(p)
        }
        points = kept
    }

    static func deviation(of p: Point3D, from a: Point3D, to b: Point3D) -> Double {
        let ab = (b.x - a.x, b.y - a.y, b.z - a.z)
        let l2 = ab.0 * ab.0 + ab.1 * ab.1 + ab.2 * ab.2
        guard l2 > 1e-18 else { return 0 }
        let t = max(0, min(1, ((p.x - a.x) * ab.0 + (p.y - a.y) * ab.1 + (p.z - a.z) * ab.2) / l2))
        let q = (a.x + ab.0 * t, a.y + ab.1 * t, a.z + ab.2 * t)
        return ((p.x - q.0) * (p.x - q.0) + (p.y - q.1) * (p.y - q.1) + (p.z - q.2) * (p.z - q.2)).squareRoot()
    }

    /// Inserts intermediate points every `interval` and drapes them on the
    /// surface (Assign Elevations ▸ "Insert intermediate grade break points").
    mutating func insertIntermediatePoints(interval: Double, surface: SurfaceQuery?) {
        points = PolygonGeometry.resample(points, closed: closed, interval: interval)
        if let s = surface { _ = drape(on: s) }
    }
}
