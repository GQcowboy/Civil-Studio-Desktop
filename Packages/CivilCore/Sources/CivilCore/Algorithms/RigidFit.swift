import Foundation

// Registration: finding the move that puts one set of points on another.
//
//   RigidFit   from pairs of points picked by hand: where a point of the cloud is, and where it should be.
//   CloudICP   from two clouds that overlap: no pairs are given; each point of the moving cloud is matched
//              to the surface of the other near it, the move that closes those gaps is found, and the two
//              steps are repeated until nothing changes (iterative closest point).
//
// Both give a `Transform3D` that only moves and turns (never stretches), with or without tilt: a "level" fit
// shifts east, north and up and turns about the vertical, which is all a levelled scan or a georeferenced
// survey should need; a full fit also leans.

public enum RigidFit {
    public struct Result: Sendable {
        /// Takes each `from` point to (near) its `to` point.
        public var transform: Transform3D
        /// How far each pair is apart after the move.
        public var residuals: [Double]
        public var rms: Double
        /// Whether the move leans (false: it shifts and turns about the vertical only).
        public var tilts: Bool
        /// Why a fit that was asked to tilt did not, when it did not.
        public var note: String?
    }

    /// The move that takes `from` onto `to`, pair by pair, as nearly as a move without stretching can.
    /// One pair shifts. Two shift, turn about the vertical and raise or lower: two points leave the roll
    /// about the line between them free, so they cannot say how a cloud leans. Three or more that are not
    /// in a line fix the lean as well, unless `level` holds the fit to shift-and-turn.
    public static func fit(from: [Point3D], to: [Point3D], level: Bool = false) -> Result? {
        let n = min(from.count, to.count)
        guard n >= 1 else { return nil }
        let a = Array(from.prefix(n)), b = Array(to.prefix(n))
        var note: String?
        var t: Transform3D
        if n == 1 {
            t = .translation(Point3D(x: b[0].x - a[0].x, y: b[0].y - a[0].y, z: b[0].z - a[0].z))
        } else if level || n == 2 {
            t = levelFit(a, b)
            if n == 2, !level { note = "Two pairs turn and shift the cloud but cannot lean it: three or more are needed for that." }
        } else if let full = fullFit(a, b) {
            t = full
        } else {
            t = levelFit(a, b)
            note = "The points picked are in a line, which leaves the lean undecided: the cloud was turned and shifted only."
        }
        let res = zip(a, b).map { p, q -> Double in
            let m = t.apply(p)
            return ((m.x - q.x) * (m.x - q.x) + (m.y - q.y) * (m.y - q.y) + (m.z - q.z) * (m.z - q.z)).squareRoot()
        }
        let rms = (res.reduce(0) { $0 + $1 * $1 } / Double(n)).squareRoot()
        return Result(transform: t, residuals: res, rms: rms, tilts: !t.isLevel, note: note)
    }

    static func centroid(_ p: [Point3D]) -> Point3D {
        let n = Double(max(p.count, 1))
        return Point3D(x: p.reduce(0) { $0 + $1.x } / n, y: p.reduce(0) { $0 + $1.y } / n, z: p.reduce(0) { $0 + $1.z } / n)
    }

    /// Shift, turn about the vertical, rise: the plan positions by least squares, the elevations by the mean.
    static func levelFit(_ a: [Point3D], _ b: [Point3D]) -> Transform3D {
        let ca = centroid(a), cb = centroid(b)
        var dot = 0.0, cross = 0.0
        for (p, q) in zip(a, b) {
            let px = p.x - ca.x, py = p.y - ca.y, qx = q.x - cb.x, qy = q.y - cb.y
            dot += px * qx + py * qy
            cross += px * qy - py * qx
        }
        let angle = (abs(dot) + abs(cross)) > 1e-15 ? atan2(cross, dot) : 0
        let turn = Transform3D.rotation(angle: angle, axis: Point3D(x: 0, y: 0, z: 1), through: ca)
        return turn.then(.translation(Point3D(x: cb.x - ca.x, y: cb.y - ca.y, z: cb.z - ca.z)))
    }

    /// Horn's closed form: the rotation is the quaternion that is the eigenvector, for the largest
    /// eigenvalue, of a 4×4 matrix made from the sums of products of the two sets about their centroids.
    /// Nil when the points are in a line (or all at one place), where the rotation is not determined.
    static func fullFit(_ a: [Point3D], _ b: [Point3D]) -> Transform3D? {
        let ca = centroid(a), cb = centroid(b)
        var s = [[Double]](repeating: [0, 0, 0], count: 3)
        var spread = [[Double]](repeating: [0, 0, 0], count: 3)
        for (p, q) in zip(a, b) {
            let u = [p.x - ca.x, p.y - ca.y, p.z - ca.z], w = [q.x - cb.x, q.y - cb.y, q.z - cb.z]
            for i in 0..<3 { for j in 0..<3 { s[i][j] += u[i] * w[j]; spread[i][j] += u[i] * u[j] } }
        }
        // In a line: the points' spread has one direction only (its second largest eigenvalue is nothing).
        guard let (vals, _) = symmetricEigen(spread) else { return nil }
        let sorted = vals.sorted(by: >)
        guard sorted[0] > 1e-18, sorted[1] > sorted[0] * 1e-9 else { return nil }
        let n: [[Double]] = [
            [s[0][0] + s[1][1] + s[2][2], s[1][2] - s[2][1], s[2][0] - s[0][2], s[0][1] - s[1][0]],
            [s[1][2] - s[2][1], s[0][0] - s[1][1] - s[2][2], s[0][1] + s[1][0], s[2][0] + s[0][2]],
            [s[2][0] - s[0][2], s[0][1] + s[1][0], -s[0][0] + s[1][1] - s[2][2], s[1][2] + s[2][1]],
            [s[0][1] - s[1][0], s[2][0] + s[0][2], s[1][2] + s[2][1], -s[0][0] - s[1][1] + s[2][2]],
        ]
        guard let (ev, vectors) = symmetricEigen(n), let best = ev.indices.max(by: { ev[$0] < ev[$1] }) else { return nil }
        var q = (0..<4).map { vectors[$0][best] }
        let l = (q.reduce(0) { $0 + $1 * $1 }).squareRoot()
        guard l > 1e-15 else { return nil }
        q = q.map { $0 / l }
        let (w, x, y, z) = (q[0], q[1], q[2], q[3])
        let m = [1 - 2 * (y * y + z * z), 2 * (x * y - w * z), 2 * (x * z + w * y),
                 2 * (x * y + w * z), 1 - 2 * (x * x + z * z), 2 * (y * z - w * x),
                 2 * (x * z - w * y), 2 * (y * z + w * x), 1 - 2 * (x * x + y * y)]
        var t = Transform3D(matrix: m)
        let moved = t.turn(ca)
        t.offset = Point3D(x: cb.x - moved.x, y: cb.y - moved.y, z: cb.z - moved.z)
        return t
    }

    /// Eigenvalues and eigenvectors (as columns: `vectors[row][k]` is the row-th part of the k-th) of a
    /// small symmetric matrix, by Jacobi rotations.
    static func symmetricEigen(_ m: [[Double]]) -> (values: [Double], vectors: [[Double]])? {
        let n = m.count
        guard n > 0, m.allSatisfy({ $0.count == n }) else { return nil }
        var a = m
        var v = (0..<n).map { i in (0..<n).map { $0 == i ? 1.0 : 0.0 } }
        for _ in 0..<(60 * n) {
            var p = 0, q = 1, big = 0.0
            for i in 0..<n { for j in (i + 1)..<n where abs(a[i][j]) > big { big = abs(a[i][j]); p = i; q = j } }
            let scale = (0..<n).reduce(0.0) { max($0, abs(a[$1][$1])) }
            if big <= 1e-15 * max(scale, 1e-300) || big == 0 { break }
            let theta = (a[q][q] - a[p][p]) / (2 * a[p][q])
            let t = (theta >= 0 ? 1.0 : -1.0) / (abs(theta) + (theta * theta + 1).squareRoot())
            let c = 1 / (t * t + 1).squareRoot(), s = t * c
            for k in 0..<n {
                let akp = a[k][p], akq = a[k][q]
                a[k][p] = c * akp - s * akq; a[k][q] = s * akp + c * akq
            }
            for k in 0..<n {
                let apk = a[p][k], aqk = a[q][k]
                a[p][k] = c * apk - s * aqk; a[q][k] = s * apk + c * aqk
            }
            for k in 0..<n {
                let vkp = v[k][p], vkq = v[k][q]
                v[k][p] = c * vkp - s * vkq; v[k][q] = s * vkp + c * vkq
            }
        }
        let values = (0..<n).map { a[$0][$0] }
        guard values.allSatisfy(\.isFinite) else { return nil }
        return (values, v)
    }

    /// Solves a small linear system by Gaussian elimination with pivoting; nil when it has no one answer.
    static func solve(_ m: [[Double]], _ r: [Double]) -> [Double]? {
        let n = r.count
        var a = m.enumerated().map { $0.element + [r[$0.offset]] }
        for col in 0..<n {
            var piv = col
            for row in (col + 1)..<n where abs(a[row][col]) > abs(a[piv][col]) { piv = row }
            guard abs(a[piv][col]) > 1e-14 else { return nil }
            a.swapAt(col, piv)
            for row in 0..<n where row != col {
                let f = a[row][col] / a[col][col]
                if f == 0 { continue }
                for k in col...n { a[row][k] -= f * a[col][k] }
            }
        }
        return (0..<n).map { a[$0][n] / a[$0][$0] }
    }
}

/// Cloud to cloud: iterative closest point, matching each point of the moving cloud to the plane of the
/// reference cloud's surface near it.
public enum CloudICP {
    public struct Options: Sendable, Equatable {
        /// How far apart a point and its match may be to count, in the points' own unit.
        public var searchDistance: Double
        /// Shift, turn about the vertical and rise only.
        public var level = false
        public var iterations = 60
        /// The share of the closest matches kept each round; the rest (what is in one cloud and not the
        /// other: a parked car, a new wall) is left out.
        public var keep = 0.8
        public init(searchDistance: Double) { self.searchDistance = searchDistance }
    }

    public struct Result: Sendable {
        /// Takes the moving cloud's points, where they are now, to where they fit the reference.
        public var transform: Transform3D
        /// The gap between the clouds, matched point to matched surface, before and after.
        public var rmsBefore: Double
        public var rmsAfter: Double
        /// Matches used in the last round, and how many points of the moving sample there were.
        public var matches: Int
        public var sample: Int
        public var iterations: Int
        public var converged: Bool
    }

    public enum Failure: Error, LocalizedError {
        case tooFewPoints
        case noOverlap(matches: Int, sample: Int)
        public var errorDescription: String? {
            switch self {
            case .tooFewPoints: return "There are too few points to fit one cloud to the other."
            case .noOverlap(let m, let s): return "Only \(m) of \(s) sampled points of the moving cloud are within the search distance of the other cloud. Bring the clouds roughly together first (Register by Points, or Move), or raise the search distance."
            }
        }
    }

    /// The reference cloud's points in a grid of small cells (a few points' spacing across), each cell with
    /// the plane through the points in and round it when they lie on one. Small cells keep a search short:
    /// once the clouds are nearly together a point's match is in its own cell or the next.
    struct Reference {
        struct Key: Hashable { var x: Int32, y: Int32, z: Int32 }
        var cell: Double
        var origin: Point3D
        var buckets: [Key: [Int32]] = [:]
        var points: [Point3D]
        /// Per point: the unit normal of the surface there, or zero when the points round it are not a surface.
        var normals: [Vector3D]

        func key(_ p: Point3D) -> Key {
            Key(x: Int32(((p.x - origin.x) / cell).rounded(.down)), y: Int32(((p.y - origin.y) / cell).rounded(.down)), z: Int32(((p.z - origin.z) / cell).rounded(.down)))
        }

        /// A cell size for these points: two and a half times their spacing over the ground they cover.
        static func cellSize(for pts: [Point3D], atMost limit: Double) -> Double {
            guard let b = Bounds2D(points: pts.map(\.plan)), !pts.isEmpty else { return limit }
            let spacing = (max(b.width * b.height, 1e-12) / Double(pts.count)).squareRoot()
            return max(min(spacing * 2.5, limit), limit * 1e-3, 1e-9)
        }

        init(_ pts: [Point3D], cell: Double) {
            self.cell = cell
            points = pts
            origin = pts.first ?? Point3D(x: 0, y: 0, z: 0)
            normals = [Vector3D](repeating: Vector3D(dx: 0, dy: 0, dz: 0), count: pts.count)
            for (i, p) in pts.enumerated() { buckets[key(p), default: []].append(Int32(i)) }
            // One plane per occupied cell, from the points in it and the 26 round it; every point in the cell takes it.
            let keys = Array(buckets.keys)
            var planes = [Vector3D?](repeating: nil, count: keys.count)
            let all = buckets
            planes.withUnsafeMutableBufferPointer { out in
                let target = out
                DispatchQueue.concurrentPerform(iterations: keys.count) { n in
                    let k = keys[n]
                    var near: [Point3D] = []
                    for dz in -1...1 { for dy in -1...1 { for dx in -1...1 {
                        if let b = all[Key(x: k.x + Int32(dx), y: k.y + Int32(dy), z: k.z + Int32(dz))] { for i in b.prefix(40) { near.append(pts[Int(i)]) } }
                    } } }
                    guard near.count >= 6, let plane = PointCloudExtraction.planeLeastSquares(near), plane.rms <= cell * 0.15 else { return }
                    target[n] = plane.normal
                }
            }
            for (n, k) in keys.enumerated() { if let normal = planes[n], let members = buckets[k] { for i in members { normals[Int(i)] = normal } } }
        }

        /// The nearest point within `limit`, by index. Looked for ring by ring outward from the point's own
        /// cell, stopping as soon as nothing farther out could be nearer.
        func nearest(_ p: Point3D, within limit: Double) -> (index: Int, distance: Double)? {
            let k = key(p)
            var best: (Int, Double)?
            let rings = max(1, Int((limit / cell).rounded(.up)))
            var l2 = limit * limit
            for ring in 0...rings {
                // Everything in the rings so far is at least (ring − 1) cells away at its nearest.
                if let b = best, ring >= 1, b.1 <= Double(ring - 1) * cell * (Double(ring - 1) * cell) { break }
                for dz in -ring...ring { for dy in -ring...ring { for dx in -ring...ring {
                    guard max(abs(dx), abs(dy), abs(dz)) == ring, let b = buckets[Key(x: k.x + Int32(dx), y: k.y + Int32(dy), z: k.z + Int32(dz))] else { continue }
                    for i in b {
                        let q = points[Int(i)]
                        let d2 = (q.x - p.x) * (q.x - p.x) + (q.y - p.y) * (q.y - p.y) + (q.z - p.z) * (q.z - p.z)
                        if d2 <= l2 { best = (Int(i), d2); l2 = d2 }
                    }
                } } }
            }
            return best.map { ($0.0, $0.1.squareRoot()) }
        }
    }

    /// Fits `moving` to `reference` (both in the same coordinates, as the clouds now stand).
    public static func fit(moving: [Point3D], reference: [Point3D], options o: Options, progress: ((Double) -> Void)? = nil, isCancelled: (() -> Bool)? = nil) throws -> Result {
        guard moving.count >= 50, reference.count >= 50, o.searchDistance > 0 else { throw Failure.tooFewPoints }
        // Everything about the moving cloud's middle, so the turns are about a point in among the points.
        let centre = RigidFit.centroid(moving)
        func local(_ p: Point3D) -> Point3D { Point3D(x: p.x - centre.x, y: p.y - centre.y, z: p.z - centre.z) }
        let placed = reference.map(local)
        let ref = Reference(placed, cell: Reference.cellSize(for: placed, atMost: o.searchDistance))
        let start = moving.map(local)
        var t = Transform3D.identity
        var rmsBefore = 0.0, rms = 0.0, matches = 0, rounds = 0, converged = false
        /// How far a match is looked for: the distance given at first, then closing in as the clouds do (never
        /// under a few cells, nor under several times the gap that is left), so that late rounds are quick
        /// and are not pulled about by far-off points.
        var reach = o.searchDistance
        var settled = 0

        /// Matches for the cloud as `t` now puts it: the point, its match, the surface's normal there (zero
        /// for none), the gap. The closest `keep` of them.
        func match(_ t: Transform3D, within limit: Double) -> [(p: Point3D, q: Point3D, n: Vector3D, gap: Double)] {
            var found = [(p: Point3D, q: Point3D, n: Vector3D, gap: Double)?](repeating: nil, count: start.count)
            found.withUnsafeMutableBufferPointer { buffer in
                let target = buffer
                DispatchQueue.concurrentPerform(iterations: start.count) { k in
                    let p = t.apply(start[k])
                    guard let (i, d) = ref.nearest(p, within: limit) else { return }
                    let q = ref.points[i], n = ref.normals[i]
                    let gap = n.length > 0.5 ? abs(n.dx * (p.x - q.x) + n.dy * (p.y - q.y) + n.dz * (p.z - q.z)) : d
                    target[k] = (p, q, n, gap)
                }
            }
            var out = found.compactMap { $0 }
            out.sort { $0.gap < $1.gap }
            return Array(out.prefix(max(1, Int(Double(out.count) * o.keep))))
        }
        func rmsOf(_ m: [(p: Point3D, q: Point3D, n: Vector3D, gap: Double)]) -> Double { m.isEmpty ? 0 : (m.reduce(0) { $0 + $1.gap * $1.gap } / Double(m.count)).squareRoot() }

        for round in 0..<max(o.iterations, 1) {
            if isCancelled?() == true { throw PointCloudIndexer.Cancelled() }
            let m = match(t, within: reach)
            if round == 0 {
                rmsBefore = rmsOf(m)
                guard m.count >= 30, Double(m.count) >= Double(start.count) * 0.05 else { throw Failure.noOverlap(matches: m.count, sample: start.count) }
            }
            let before = rms
            matches = m.count; rms = rmsOf(m); rounds = round + 1
            reach = min(o.searchDistance, max(reach * 0.75, ref.cell * 4, rms * 6))
            // The small move x = (turn about x, y, z; shift x, y, z) that closes the gaps, by least squares.
            // On a surface the gap is along the normal: n · (p + w × p + s − q). Off one, all three ways.
            let unknowns = o.level ? 4 : 6
            var ata = [[Double]](repeating: [Double](repeating: 0, count: unknowns), count: unknowns)
            var atb = [Double](repeating: 0, count: unknowns)
            func add(_ row: [Double], _ rhs: Double) {
                for i in 0..<unknowns { atb[i] += row[i] * rhs; for j in 0..<unknowns { ata[i][j] += row[i] * row[j] } }
            }
            for (p, q, n, _) in m {
                let directions: [Vector3D] = n.length > 0.5 ? [n] : [Vector3D(dx: 1, dy: 0, dz: 0), Vector3D(dx: 0, dy: 1, dz: 0), Vector3D(dx: 0, dy: 0, dz: 1)]
                for d in directions {
                    // d · (w × p) = w · (p × d)
                    let c = Vector3D(dx: p.y * d.dz - p.z * d.dy, dy: p.z * d.dx - p.x * d.dz, dz: p.x * d.dy - p.y * d.dx)
                    let rhs = -(d.dx * (p.x - q.x) + d.dy * (p.y - q.y) + d.dz * (p.z - q.z))
                    add(o.level ? [c.dz, d.dx, d.dy, d.dz] : [c.dx, c.dy, c.dz, d.dx, d.dy, d.dz], rhs)
                }
            }
            // A touch of damping keeps a direction the surfaces say nothing about (sliding along a flat floor) still.
            let trace = (0..<unknowns).reduce(0.0) { $0 + ata[$1][$1] }
            for i in 0..<unknowns { ata[i][i] += trace * 1e-9 + 1e-12 }
            guard let x = RigidFit.solve(ata, atb) else { break }
            let w = o.level ? Point3D(x: 0, y: 0, z: x[0]) : Point3D(x: x[0], y: x[1], z: x[2])
            let shift = o.level ? Point3D(x: x[1], y: x[2], z: x[3]) : Point3D(x: x[3], y: x[4], z: x[5])
            let angle = (w.x * w.x + w.y * w.y + w.z * w.z).squareRoot()
            let step = (angle > 1e-15 ? Transform3D.rotation(angle: angle, axis: w) : .identity).then(.translation(shift))
            t = t.then(step)
            progress?(Double(round + 1) / Double(max(o.iterations, 1)))
            let moved = (shift.x * shift.x + shift.y * shift.y + shift.z * shift.z).squareRoot()
            // Settled: the step is a hair, or the gap has stopped closing for three rounds running.
            if angle < 2e-6, moved < ref.cell * 2e-3 { converged = true; break }
            settled = round > 0 && abs(before - rms) <= max(rms, 1e-12) * 2e-3 ? settled + 1 : 0
            if settled >= 3 { converged = true; break }
        }
        let last = match(t, within: reach)
        rms = rmsOf(last); matches = last.count
        // Back to the clouds' own coordinates: local(p) → t → + centre.
        let whole = Transform3D.translation(Point3D(x: -centre.x, y: -centre.y, z: -centre.z)).then(t).then(.translation(centre))
        return Result(transform: whole, rmsBefore: rmsBefore, rmsAfter: rms, matches: matches, sample: start.count, iterations: rounds, converged: converged)
    }
}

extension PointCloudSampler {
    /// A spread of a cloud's points, about `target` of them: the octree's coarsest levels, which are an even
    /// thinning of the whole. `place` puts each where it is in the drawing and can leave points out (nil).
    /// `within` (a box of file space) leaves out the parts of the octree that are elsewhere.
    public static func points(file: LasFile, hierarchy: PointCloudHierarchy, target: Int, within box: (lo: Point3D, hi: Point3D)? = nil, place: (Point3D, UInt8) -> Point3D?) throws -> [Point3D] {
        let h = file.header
        var out: [Point3D] = []
        var level: [VoxelKey] = [.root]
        while !level.isEmpty, out.count < target {
            var next: [VoxelKey] = []
            for k in level {
                guard let e = hierarchy.entry(k) else { continue }
                if let box {
                    let b = hierarchy.bounds(of: k)
                    guard b.max.x >= box.lo.x, b.min.x <= box.hi.x, b.max.y >= box.lo.y, b.min.y <= box.hi.y, b.max.z >= box.lo.z, b.min.z <= box.hi.z else { continue }
                }
                if e.pointCount > 0 {
                    let b = file.decode(try file.records(of: e))
                    for i in 0..<b.count { if let p = place(b.point(i, header: h), b.classification[i]) { out.append(p) } }
                }
                next.append(contentsOf: hierarchy.childKeys(of: k))
            }
            level = next
        }
        return out
    }
}
