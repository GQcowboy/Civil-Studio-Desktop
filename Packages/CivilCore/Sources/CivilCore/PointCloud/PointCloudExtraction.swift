import Foundation

// Feature extraction from point clouds (Civil 3D's Extract Edge / Corner /
// Center Line and TBC's feature extraction): robust plane fits by RANSAC
// around a picked point, intersected into lines and corners; cylinder axes
// for poles and pipes by principal axis.

/// A plane n·p = d with unit normal.
public struct FittedPlane: Sendable {
    public var normal: Vector3D
    public var d: Double
    public var inliers: Int
    public var rms: Double
    public func distance(_ p: Point3D) -> Double { normal.dx * p.x + normal.dy * p.y + normal.dz * p.z - d }
    public func project(_ p: Point3D) -> Point3D { let t = distance(p); return Point3D(x: p.x - normal.dx * t, y: p.y - normal.dy * t, z: p.z - normal.dz * t) }
}

public struct Vector3D: Hashable, Sendable {
    public var dx: Double, dy: Double, dz: Double
    public init(dx: Double, dy: Double, dz: Double) { self.dx = dx; self.dy = dy; self.dz = dz }
    public var length: Double { (dx * dx + dy * dy + dz * dz).squareRoot() }
    public var normalized: Vector3D { let l = length; return l > 0 ? Vector3D(dx: dx / l, dy: dy / l, dz: dz / l) : self }
    public func dot(_ o: Vector3D) -> Double { dx * o.dx + dy * o.dy + dz * o.dz }
    public func cross(_ o: Vector3D) -> Vector3D { Vector3D(dx: dy * o.dz - dz * o.dy, dy: dz * o.dx - dx * o.dz, dz: dx * o.dy - dy * o.dx) }
    public static func - (a: Vector3D, b: Vector3D) -> Vector3D { Vector3D(dx: a.dx - b.dx, dy: a.dy - b.dy, dz: a.dz - b.dz) }
    public static func * (v: Vector3D, k: Double) -> Vector3D { Vector3D(dx: v.dx * k, dy: v.dy * k, dz: v.dz * k) }
}

public extension Point3D {
    static func + (p: Point3D, v: Vector3D) -> Point3D { Point3D(x: p.x + v.dx, y: p.y + v.dy, z: p.z + v.dz) }
    static func - (a: Point3D, b: Point3D) -> Vector3D { Vector3D(dx: a.x - b.x, dy: a.y - b.y, dz: a.z - b.z) }
}

public enum PointCloudExtraction {
    /// Deterministic random source for RANSAC.
    struct Rand { var s: UInt64; mutating func next(_ n: Int) -> Int { s &+= 0x9E3779B97F4A7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; z ^= z >> 31; return Int(z % UInt64(max(n, 1))) } }

    /// Least-squares plane through the points (PCA: the normal is the smallest-variance axis).
    public static func planeLeastSquares(_ pts: [Point3D]) -> FittedPlane? {
        guard pts.count >= 3 else { return nil }
        let n = Double(pts.count)
        let c = Point3D(x: pts.reduce(0) { $0 + $1.x } / n, y: pts.reduce(0) { $0 + $1.y } / n, z: pts.reduce(0) { $0 + $1.z } / n)
        var xx = 0.0, xy = 0.0, xz = 0.0, yy = 0.0, yz = 0.0, zz = 0.0
        for p in pts { let dx = p.x - c.x, dy = p.y - c.y, dz = p.z - c.z; xx += dx * dx; xy += dx * dy; xz += dx * dz; yy += dy * dy; yz += dy * dz; zz += dz * dz }
        guard let axes = eigenvectors3([[xx, xy, xz], [xy, yy, yz], [xz, yz, zz]]) else { return nil }
        let nrm = axes.min.normalized
        let d = nrm.dx * c.x + nrm.dy * c.y + nrm.dz * c.z
        var plane = FittedPlane(normal: nrm, d: d, inliers: pts.count, rms: 0)
        plane.rms = (pts.reduce(0) { let e = plane.distance($1); return $0 + e * e } / n).squareRoot()
        return plane
    }

    /// RANSAC plane: the plane with the most points within `tolerance`, refined by least squares on its inliers.
    public static func planeRANSAC(_ pts: [Point3D], tolerance: Double, iterations: Int = 200, seed: UInt64 = 1) -> (plane: FittedPlane, inlierIndices: [Int])? {
        guard pts.count >= 3 else { return nil }
        var rng = Rand(s: seed)
        var best: (FittedPlane, [Int])? = nil
        for _ in 0..<iterations {
            let a = pts[rng.next(pts.count)], b = pts[rng.next(pts.count)], c = pts[rng.next(pts.count)]
            let nrm = (b - a).cross(c - a)
            guard nrm.length > 1e-12 else { continue }
            let u = nrm.normalized
            let d = u.dx * a.x + u.dy * a.y + u.dz * a.z
            var inl: [Int] = []
            for (i, p) in pts.enumerated() where abs(u.dx * p.x + u.dy * p.y + u.dz * p.z - d) <= tolerance { inl.append(i) }
            if inl.count > (best?.1.count ?? 2) { best = (FittedPlane(normal: u, d: d, inliers: inl.count, rms: 0), inl) }
        }
        guard let (_, inl) = best, inl.count >= 3, var refined = planeLeastSquares(inl.map { pts[$0] }) else { return nil }
        refined.inliers = inl.count
        return (refined, inl)
    }

    /// Up to `count` dominant planes, each fitted on the points the previous ones left over.
    public static func planes(_ pts: [Point3D], count: Int, tolerance: Double, minimumInliers: Int) -> [(plane: FittedPlane, points: [Point3D])] {
        var remaining = pts
        var out: [(FittedPlane, [Point3D])] = []
        for k in 0..<count {
            guard remaining.count >= max(minimumInliers, 3), let (plane, inl) = planeRANSAC(remaining, tolerance: tolerance, seed: UInt64(k + 1)), inl.count >= minimumInliers else { break }
            let set = Set(inl)
            out.append((plane, inl.map { remaining[$0] }))
            remaining = remaining.enumerated().filter { !set.contains($0.offset) }.map(\.element)
        }
        return out
    }

    public struct Edge: Sendable {
        public var start: Point3D
        public var end: Point3D
        public var planes: (FittedPlane, FittedPlane)
        public var direction: Vector3D { (end - start).normalized }
        public var length: Double { (end - start).length }
    }

    /// The line where the two dominant planes of a neighbourhood meet, clipped to the extent of their points.
    public static func extractEdge(_ pts: [Point3D], tolerance: Double) -> Edge? {
        // Up to three planes; the edge is the most perpendicular pair (a curb's top and
        // ground are both horizontal and never meet, its face does).
        let fits = planes(pts, count: 3, tolerance: tolerance, minimumInliers: max(10, pts.count / 40))
        guard fits.count >= 2 else { return nil }
        var bestPair: (Int, Int, Double)? = nil
        for i in 0..<fits.count { for j in (i + 1)..<fits.count {
            let s = fits[i].plane.normal.cross(fits[j].plane.normal).length
            if bestPair == nil || s > bestPair!.2 { bestPair = (i, j, s) }
        } }
        guard let (i, j, s) = bestPair, s > 0.05 else { return nil }   // only parallel planes: no edge
        let (p1, p2) = (fits[i].plane, fits[j].plane)
        let u = p1.normal.cross(p2.normal).normalized
        // A point on both planes: solve with the third constraint u·p = u·centroid.
        let all = fits[i].points + fits[j].points
        let c = Point3D(x: all.reduce(0) { $0 + $1.x } / Double(all.count), y: all.reduce(0) { $0 + $1.y } / Double(all.count), z: all.reduce(0) { $0 + $1.z } / Double(all.count))
        guard let p0 = solve3([[p1.normal.dx, p1.normal.dy, p1.normal.dz], [p2.normal.dx, p2.normal.dy, p2.normal.dz], [u.dx, u.dy, u.dz]], [p1.d, p2.d, u.dot(c - Point3D(x: 0, y: 0, z: 0))]) else { return nil }
        let origin = Point3D(x: p0[0], y: p0[1], z: p0[2])
        // Extent: projections of both planes' points onto the line.
        let ts = all.map { u.dot($0 - origin) }
        guard let tmin = ts.min(), let tmax = ts.max(), tmax - tmin > 1e-6 else { return nil }
        return Edge(start: origin + u * tmin, end: origin + u * tmax, planes: (p1, p2))
    }

    /// The point where the three dominant planes of a neighbourhood meet.
    public static func extractCorner(_ pts: [Point3D], tolerance: Double) -> (point: Point3D, planes: [FittedPlane])? {
        // Scanned walls are far denser than the floor between them, so the third plane may be small.
        let fits = planes(pts, count: 3, tolerance: tolerance, minimumInliers: max(8, pts.count / 60))
        guard fits.count == 3 else { return nil }
        let n = fits.map(\.plane.normal)
        guard abs(n[0].cross(n[1]).dot(n[2])) > 0.05 else { return nil }   // degenerate (planes share a line)
        guard let s = solve3(n.map { [$0.dx, $0.dy, $0.dz] }, fits.map(\.plane.d)) else { return nil }
        return (Point3D(x: s[0], y: s[1], z: s[2]), fits.map(\.plane))
    }

    public struct Cylinder: Sendable {
        public var start: Point3D
        public var end: Point3D
        public var radius: Double
        public var rms: Double
        public var axis: Vector3D { (end - start).normalized }
        public var length: Double { (end - start).length }
    }

    /// Axis and radius of a cylinder (pole, pipe) from points on its surface:
    /// the principal axis of the neighbourhood, radius from the mean distance,
    /// then one refinement on the inliers.
    public static func extractCylinder(_ pts: [Point3D], tolerance: Double) -> Cylinder? {
        guard pts.count >= 12 else { return nil }
        func fit(_ sample: [Point3D]) -> Cylinder? {
            let n = Double(sample.count)
            let c = Point3D(x: sample.reduce(0) { $0 + $1.x } / n, y: sample.reduce(0) { $0 + $1.y } / n, z: sample.reduce(0) { $0 + $1.z } / n)
            var xx = 0.0, xy = 0.0, xz = 0.0, yy = 0.0, yz = 0.0, zz = 0.0
            for p in sample { let dx = p.x - c.x, dy = p.y - c.y, dz = p.z - c.z; xx += dx * dx; xy += dx * dy; xz += dx * dz; yy += dy * dy; yz += dy * dz; zz += dz * dz }
            guard let axes = eigenvectors3([[xx, xy, xz], [xy, yy, yz], [xz, yz, zz]]) else { return nil }
            let u = axes.max.normalized
            // Axis position: the centroid of the surface points lies on the axis for a full cylinder;
            // for a partial scan, shift to the circle centre fitted in the plane perpendicular to the axis.
            let (e1, e2) = basis(perpendicularTo: u)
            let planar = sample.map { p -> Point2D in let v = p - c; return Point2D(x: v.dot(e1), y: v.dot(e2)) }
            guard let circle = fitCircle(planar) else { return nil }
            let center = c + e1 * circle.center.x + e2 * circle.center.y
            let ts = sample.map { u.dot($0 - center) }
            let rms = (sample.reduce(0) { acc, p in let v = p - center; let r = (v - u * u.dot(v)).length; return acc + (r - circle.radius) * (r - circle.radius) } / n).squareRoot()
            return Cylinder(start: center + u * ts.min()!, end: center + u * ts.max()!, radius: circle.radius, rms: rms)
        }
        guard let first = fit(pts) else { return nil }
        let inl = pts.filter { p in let v = p - first.start; let r = (v - first.axis * first.axis.dot(v)).length; return abs(r - first.radius) <= tolerance }
        guard inl.count >= 12 else { return first }
        return fit(inl) ?? first
    }

    /// Algebraic (Kåsa) circle fit.
    static func fitCircle(_ pts: [Point2D]) -> (center: Point2D, radius: Double)? {
        guard pts.count >= 3 else { return nil }
        var sxx = 0.0, sxy = 0.0, syy = 0.0, sx = 0.0, sy = 0.0, sxz = 0.0, syz = 0.0, sz = 0.0
        let n = Double(pts.count)
        for p in pts { let z = p.x * p.x + p.y * p.y; sxx += p.x * p.x; sxy += p.x * p.y; syy += p.y * p.y; sx += p.x; sy += p.y; sxz += p.x * z; syz += p.y * z; sz += z }
        guard let s = solve3([[sxx, sxy, sx], [sxy, syy, sy], [sx, sy, n]], [sxz, syz, sz]) else { return nil }
        let a = s[0] / 2, b = s[1] / 2
        let r2 = s[2] + a * a + b * b
        guard r2 > 0 else { return nil }
        return (Point2D(x: a, y: b), r2.squareRoot())
    }

    static func basis(perpendicularTo u: Vector3D) -> (Vector3D, Vector3D) {
        let helper = abs(u.dz) < 0.9 ? Vector3D(dx: 0, dy: 0, dz: 1) : Vector3D(dx: 1, dy: 0, dz: 0)
        let e1 = u.cross(helper).normalized
        return (e1, u.cross(e1).normalized)
    }

    /// Solves a 3×3 system by Gaussian elimination with pivoting.
    static func solve3(_ m: [[Double]], _ r: [Double]) -> [Double]? {
        var a = m.enumerated().map { $0.element + [r[$0.offset]] }
        for col in 0..<3 {
            var piv = col
            for row in col..<3 where abs(a[row][col]) > abs(a[piv][col]) { piv = row }
            guard abs(a[piv][col]) > 1e-12 else { return nil }
            a.swapAt(col, piv)
            for row in 0..<3 where row != col {
                let f = a[row][col] / a[col][col]
                for k in col..<4 { a[row][k] -= f * a[col][k] }
            }
        }
        return (0..<3).map { a[$0][3] / a[$0][$0] }
    }

    /// Eigenvectors of a symmetric 3×3 matrix (Jacobi rotations): the axes of least and most variance.
    static func eigenvectors3(_ m: [[Double]]) -> (min: Vector3D, max: Vector3D)? {
        var a = m
        var v: [[Double]] = [[1, 0, 0], [0, 1, 0], [0, 0, 1]]
        for _ in 0..<50 {
            var p = 0, q = 1
            var maxOff = abs(a[0][1])
            if abs(a[0][2]) > maxOff { maxOff = abs(a[0][2]); p = 0; q = 2 }
            if abs(a[1][2]) > maxOff { maxOff = abs(a[1][2]); p = 1; q = 2 }
            if maxOff < 1e-14 { break }
            let theta = (a[q][q] - a[p][p]) / (2 * a[p][q])
            let t = (theta >= 0 ? 1.0 : -1.0) / (abs(theta) + (theta * theta + 1).squareRoot())
            let c = 1 / (t * t + 1).squareRoot(), s = t * c
            for k in 0..<3 {
                let akp = a[k][p], akq = a[k][q]
                a[k][p] = c * akp - s * akq; a[k][q] = s * akp + c * akq
            }
            for k in 0..<3 {
                let apk = a[p][k], aqk = a[q][k]
                a[p][k] = c * apk - s * aqk; a[q][k] = s * apk + c * aqk
            }
            for k in 0..<3 {
                let vkp = v[k][p], vkq = v[k][q]
                v[k][p] = c * vkp - s * vkq; v[k][q] = s * vkp + c * vkq
            }
        }
        let evals = [a[0][0], a[1][1], a[2][2]]
        guard evals.allSatisfy({ $0.isFinite }) else { return nil }
        let imin = evals.indices.min { evals[$0] < evals[$1] }!, imax = evals.indices.max { evals[$0] < evals[$1] }!
        return (Vector3D(dx: v[0][imin], dy: v[1][imin], dz: v[2][imin]), Vector3D(dx: v[0][imax], dy: v[1][imax], dz: v[2][imax]))
    }
}

// MARK: - Export and ground classification

public enum PointCloudExport {
    public enum Format: String, CaseIterable, Sendable { case las = "LAS", copc = "COPC (LAZ)", pnezd = "PNEZD text" }

    /// Writes the points the filter accepts (file coordinates in, drawing
    /// coordinates via `toDrawing` for text) to `output`. With `placed`, a LAS or COPC file gets drawing
    /// coordinates too: the cloud as it stands in the drawing, unit, placement and registration applied,
    /// which is how a registered cloud is written out as a file that needs no setting again.
    public static func export(file: LasFile, hierarchy: PointCloudHierarchy, format: Format, to output: URL, accept: ((Point3D, UInt8) -> Bool)?, toDrawing: (Point3D) -> Point3D, classification: ((Point3D, UInt8) -> UInt8)? = nil, placed: Bool = false, progress: ((Double) -> Void)? = nil, isCancelled: (() -> Bool)? = nil) throws -> UInt64 {
        let h = file.header
        let keys = hierarchy.entries.values.filter { $0.pointCount > 0 }.map(\.key).sorted()
        var count: UInt64 = 0
        switch format {
        case .pnezd:
            try? FileManager.default.removeItem(at: output)
            guard FileManager.default.createFile(atPath: output.path, contents: nil) else { throw LasError.corrupt("cannot create \(output.lastPathComponent)") }
            let fh = try FileHandle(forWritingTo: output)
            defer { try? fh.close() }
            var buffer = ""
            for (i, k) in keys.enumerated() {
                if isCancelled?() == true { throw PointCloudIndexer.Cancelled() }
                guard let e = hierarchy.entry(k) else { continue }
                let b = file.decode(try file.records(of: e))
                for j in 0..<b.count {
                    let p = b.point(j, header: h)
                    var cls = b.classification[j]
                    if let classification { cls = classification(p, cls) }
                    if let accept, !accept(p, cls) { continue }
                    count += 1
                    let d = toDrawing(p)
                    buffer += String(format: "%llu,%.4f,%.4f,%.4f,%@\n", count, d.y, d.x, d.z, PointCloudStyle.classificationNames[Int(cls)] ?? "PC")
                    if buffer.utf8.count > 1 << 20 { try fh.write(contentsOf: Data(buffer.utf8)); buffer = "" }
                }
                progress?(Double(i + 1) / Double(keys.count))
            }
            try fh.write(contentsOf: Data(buffer.utf8))
        case .las, .copc:
            let lasURL = format == .las ? output : output.deletingLastPathComponent().appendingPathComponent(".\(output.deletingPathExtension().lastPathComponent)-export-\(UUID().uuidString.prefix(6)).las")
            let writer = try LasWriter(url: lasURL, hasColor: h.layout.rgbOffset != nil, scale: min(h.scale.x, h.scale.y, h.scale.z))
            for (i, k) in keys.enumerated() {
                if isCancelled?() == true { throw PointCloudIndexer.Cancelled() }
                guard let e = hierarchy.entry(k) else { continue }
                let b = file.decode(try file.records(of: e))
                for j in 0..<b.count {
                    let p = b.point(j, header: h)
                    var cls = b.classification[j]
                    if let classification { cls = classification(p, cls) }
                    if let accept, !accept(p, cls) { continue }
                    let w = placed ? toDrawing(p) : p
                    try writer.add(CloudPoint(x: w.x, y: w.y, z: w.z, intensity: b.intensity[j], rgb: b.rgb.map { ($0[3 * j], $0[3 * j + 1], $0[3 * j + 2]) }, classification: cls))
                    count += 1
                }
                progress?(Double(i + 1) / Double(keys.count) * (format == .copc ? 0.5 : 1))
            }
            try writer.finish()
            if format == .copc {
                defer { try? FileManager.default.removeItem(at: lasURL) }
                let src = try LasFile(url: lasURL)
                _ = try PointCloudIndexer.build(source: src, to: output, progress: { _, f in progress?(0.5 + f * 0.5) }, isCancelled: isCancelled)
            }
        }
        return count
    }
}

/// Classify Ground from a surface: points within a tolerance of the surface become class 2; ground points
/// over the surface but farther from it than that become class 1; everything else, and everything where
/// the surface is not, keeps its class. Written as a new COPC file. `classification` is applied first
/// (manual regions are baked into the file).
public enum GroundClassifier {
    public static func classify(file: LasFile, hierarchy: PointCloudHierarchy, ground: SurfaceQuery, toDrawing: @escaping (Point3D) -> Point3D, tolerance: Double, to output: URL, classification: ((Point3D, UInt8) -> UInt8)? = nil, progress: ((Double) -> Void)? = nil, isCancelled: (() -> Bool)? = nil) throws -> (points: UInt64, ground: Int) {
        var groundCount = 0
        let lock = NSLock()
        let n = try PointCloudExport.export(file: file, hierarchy: hierarchy, format: .copc, to: output, accept: nil, toDrawing: toDrawing, classification: { p, file in
            let old = classification?(p, file) ?? file
            let d = toDrawing(p)
            // Where the surface does not reach there is nothing to judge a point by: it stays what it was. (It
            // used to be struck off as ground, so a surface over part of a site wiped the ground everywhere else.)
            guard let z = ground.elevation(at: d.plan) else { return old }
            if abs(d.z - z) <= tolerance { lock.lock(); groundCount += 1; lock.unlock(); return 2 }
            return old == 2 ? 1 : old
        }, progress: progress, isCancelled: isCancelled)
        return (n, groundCount)
    }
}
