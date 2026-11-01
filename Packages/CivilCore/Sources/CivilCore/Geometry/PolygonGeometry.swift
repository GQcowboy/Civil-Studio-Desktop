import Foundation

/// Plan-geometry helpers for parcels, feature lines and grading footprints.
public enum PolygonGeometry {
    /// Unsigned area by the shoelace formula.
    public static func area(_ v: [Point2D]) -> Double { abs(signedArea(v)) }

    /// Positive for counter-clockwise rings.
    public static func signedArea(_ v: [Point2D]) -> Double {
        guard v.count >= 3 else { return 0 }
        var s = 0.0
        for i in 0..<v.count {
            let a = v[i], b = v[(i + 1) % v.count]
            s += a.x * b.y - b.x * a.y
        }
        return s / 2
    }

    public static func perimeter(_ v: [Point2D], closed: Bool) -> Double {
        guard v.count >= 2 else { return 0 }
        var l = 0.0
        for i in 0..<(v.count - 1) { l += v[i].distance(to: v[i + 1]) }
        if closed, v.count >= 3 { l += v[v.count - 1].distance(to: v[0]) }
        return l
    }

    public static func centroid(_ v: [Point2D]) -> Point2D? {
        guard !v.isEmpty else { return nil }
        let a = signedArea(v)
        if abs(a) < 1e-12 {
            let n = Double(v.count)
            return Point2D(x: v.reduce(0) { $0 + $1.x } / n, y: v.reduce(0) { $0 + $1.y } / n)
        }
        var cx = 0.0, cy = 0.0
        for i in 0..<v.count {
            let p = v[i], q = v[(i + 1) % v.count]
            let f = p.x * q.y - q.x * p.y
            cx += (p.x + q.x) * f; cy += (p.y + q.y) * f
        }
        return Point2D(x: cx / (6 * a), y: cy / (6 * a))
    }

    /// Even-odd point-in-polygon test.
    public static func contains(_ v: [Point2D], _ p: Point2D) -> Bool {
        guard v.count >= 3 else { return false }
        var inside = false
        var j = v.count - 1
        for i in 0..<v.count {
            let a = v[i], b = v[j]
            if (a.y > p.y) != (b.y > p.y) {
                let x = (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x
                if p.x < x { inside.toggle() }
            }
            j = i
        }
        return inside
    }

    public static func isClockwise(_ v: [Point2D]) -> Bool { signedArea(v) < 0 }

    /// Distance from `p` to the nearest point of the polyline.
    public static func distance(from p: Point2D, toPolyline v: [Point2D], closed: Bool) -> Double {
        guard let f = v.first else { return .infinity }
        guard v.count > 1 else { return f.distance(to: p) }
        var best = Double.infinity
        let n = closed ? v.count : v.count - 1
        for i in 0..<n {
            best = min(best, distance(from: p, toSegment: v[i], v[(i + 1) % v.count]))
        }
        return best
    }

    public static func distance(from p: Point2D, toSegment a: Point2D, _ b: Point2D) -> Double {
        let ab = b - a
        let l2 = ab.dot(ab)
        if l2 < 1e-18 { return a.distance(to: p) }
        let t = max(0, min(1, (p - a).dot(ab) / l2))
        return (a + ab * t).distance(to: p)
    }

    /// Ear-clipping triangulation of a simple polygon; indices into `v`.
    public static func triangulate(_ v: [Point2D]) -> [(Int, Int, Int)] {
        guard v.count >= 3 else { return [] }
        var idx = Array(0..<v.count)
        if isClockwise(v) { idx.reverse() }
        var out: [(Int, Int, Int)] = []
        var guardCount = 0
        while idx.count > 3, guardCount < 10_000 {
            guardCount += 1
            var clipped = false
            for i in 0..<idx.count {
                let i0 = idx[(i + idx.count - 1) % idx.count], i1 = idx[i], i2 = idx[(i + 1) % idx.count]
                let a = v[i0], b = v[i1], c = v[i2]
                let cross = (b - a).cross(c - a)
                if cross <= 1e-12 { continue }  // reflex or degenerate
                var ear = true
                for k in idx where k != i0 && k != i1 && k != i2 {
                    if pointInTriangle(v[k], a, b, c) { ear = false; break }
                }
                if ear {
                    out.append((i0, i1, i2))
                    idx.remove(at: i)
                    clipped = true
                    break
                }
            }
            if !clipped {
                // Degenerate input: fall back to a fan.
                for i in 1..<(idx.count - 1) { out.append((idx[0], idx[i], idx[i + 1])) }
                return out
            }
        }
        if idx.count == 3 { out.append((idx[0], idx[1], idx[2])) }
        return out
    }

    static func pointInTriangle(_ p: Point2D, _ a: Point2D, _ b: Point2D, _ c: Point2D) -> Bool {
        let d1 = (b - a).cross(p - a), d2 = (c - b).cross(p - b), d3 = (a - c).cross(p - c)
        let neg = d1 < 0 || d2 < 0 || d3 < 0, pos = d1 > 0 || d2 > 0 || d3 > 0
        return !(neg && pos)
    }

    /// Resamples a polyline at `interval`, keeping every vertex.
    public static func resample(_ pts: [Point3D], closed: Bool, interval: Double) -> [Point3D] {
        guard pts.count >= 2, interval > 0 else { return pts }
        var out: [Point3D] = []
        let n = closed ? pts.count : pts.count - 1
        for i in 0..<n {
            let a = pts[i], b = pts[(i + 1) % pts.count]
            out.append(a)
            let d = a.plan.distance(to: b.plan)
            let k = Int(d / interval)
            if k >= 1 {
                for j in 1..<max(k, 1) where Double(j) * interval < d - 1e-9 {
                    let t = Double(j) * interval / d
                    out.append(Point3D(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t, z: a.z + (b.z - a.z) * t))
                }
            }
        }
        if !closed { out.append(pts[pts.count - 1]) }
        return out
    }
}

/// Surveying bearings for parcel segment labels and the layout tracker.
public enum Bearing {
    /// Degrees clockwise from north.
    public static func azimuthDegrees(from a: Point2D, to b: Point2D) -> Double {
        var az = atan2(b.x - a.x, b.y - a.y) * 180 / .pi
        while az < 0 { az += 360 }
        while az >= 360 { az -= 360 }
        return az
    }

    /// Quadrant bearing such as "N 45°30'15\" E".
    public static func quadrantBearing(from a: Point2D, to b: Point2D) -> String {
        let az = azimuthDegrees(from: a, to: b)
        let ns: String, ew: String, ang: Double
        switch az {
        case 0...90: ns = "N"; ew = "E"; ang = az
        case 90..<180: ns = "S"; ew = "E"; ang = 180 - az
        case 180..<270: ns = "S"; ew = "W"; ang = az - 180
        default: ns = "N"; ew = "W"; ang = 360 - az
        }
        return "\(ns) \(dms(ang)) \(ew)"
    }

    public static func dms(_ degrees: Double) -> String {
        let total = Int((degrees * 3600).rounded())
        let d = total / 3600, m = (total % 3600) / 60, s = total % 60
        return String(format: "%02d°%02d'%02d\"", d, m, s)
    }
}
