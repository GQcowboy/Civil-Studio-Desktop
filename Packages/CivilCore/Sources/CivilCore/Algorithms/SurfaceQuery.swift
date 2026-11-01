import Foundation

/// Elevation and location queries against a TIN, with a uniform grid index so
/// repeated queries (profile sampling, sections, volumes, the coordinate
/// tracker) stay fast.
public final class SurfaceQuery: @unchecked Sendable {
    public let surface: TinSurface
    private let bounds: Bounds2D
    private let cellsX: Int
    private let cellsY: Int
    private let cellW: Double
    private let cellH: Double
    private var grid: [[Int]]

    public init(surface: TinSurface) {
        self.surface = surface
        let b = surface.bounds ?? Bounds2D(minX: 0, minY: 0, maxX: 1, maxY: 1)
        bounds = b
        let n = max(1, surface.triangles.count)
        let side = max(1, Int(Double(n).squareRoot()))
        cellsX = side; cellsY = side
        cellW = max(b.width, 1e-9) / Double(side)
        cellH = max(b.height, 1e-9) / Double(side)
        grid = Array(repeating: [], count: side * side)
        for (ti, t) in surface.triangles.enumerated() {
            let ps = t.indices.map { surface.vertices[$0].plan }
            guard let tb = Bounds2D(points: ps) else { continue }
            let (x0, y0) = cell(for: Point2D(x: tb.minX, y: tb.minY))
            let (x1, y1) = cell(for: Point2D(x: tb.maxX, y: tb.maxY))
            for cy in y0...y1 { for cx in x0...x1 { grid[cy * cellsX + cx].append(ti) } }
        }
    }

    private func cell(for p: Point2D) -> (Int, Int) {
        let cx = min(cellsX - 1, max(0, Int((p.x - bounds.minX) / cellW)))
        let cy = min(cellsY - 1, max(0, Int((p.y - bounds.minY) / cellH)))
        return (cx, cy)
    }

    /// Index of the triangle containing `p`, or nil when outside the surface.
    public func triangleIndex(containing p: Point2D) -> Int? {
        guard p.x >= bounds.minX, p.x <= bounds.maxX, p.y >= bounds.minY, p.y <= bounds.maxY else { return nil }
        let (cx, cy) = cell(for: p)
        for ti in grid[cy * cellsX + cx] {
            let t = surface.triangles[ti]
            let a = surface.vertices[t.a].plan, b = surface.vertices[t.b].plan, c = surface.vertices[t.c].plan
            if SurfaceQuery.contains(a, b, c, p) { return ti }
        }
        return nil
    }

    static func contains(_ a: Point2D, _ b: Point2D, _ c: Point2D, _ p: Point2D) -> Bool {
        let d1 = (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x)
        let d2 = (c.x - b.x) * (p.y - b.y) - (c.y - b.y) * (p.x - b.x)
        let d3 = (a.x - c.x) * (p.y - c.y) - (a.y - c.y) * (p.x - c.x)
        let eps = -1e-9
        let hasNeg = d1 < eps || d2 < eps || d3 < eps
        let hasPos = d1 > -eps || d2 > -eps || d3 > -eps
        return !(hasNeg && hasPos) || (d1 >= eps && d2 >= eps && d3 >= eps) || (d1 <= -eps && d2 <= -eps && d3 <= -eps)
    }

    /// Interpolated elevation at a plan point (Civil 3D `FindElevationAtXY`).
    public func elevation(at p: Point2D) -> Double? {
        guard let ti = triangleIndex(containing: p) else { return nil }
        let t = surface.triangles[ti]
        let a = surface.vertices[t.a], b = surface.vertices[t.b], c = surface.vertices[t.c]
        let det = (b.y - c.y) * (a.x - c.x) + (c.x - b.x) * (a.y - c.y)
        guard abs(det) > 1e-18 else { return (a.z + b.z + c.z) / 3 }
        let l1 = ((b.y - c.y) * (p.x - c.x) + (c.x - b.x) * (p.y - c.y)) / det
        let l2 = ((c.y - a.y) * (p.x - c.x) + (a.x - c.x) * (p.y - c.y)) / det
        let l3 = 1 - l1 - l2
        return l1 * a.z + l2 * b.z + l3 * c.z
    }

    /// Samples elevations along a polyline at `interval`, adding a sample at
    /// every vertex and at every TIN edge crossing so the profile is exact.
    public func sample(along path: [Point2D], interval: Double, startStation: Double = 0) -> [ProfileSample] {
        var out: [ProfileSample] = []
        var station = startStation
        guard path.count >= 2 else { return out }
        for i in 0..<(path.count - 1) {
            let a = path[i], b = path[i + 1]
            let len = a.distance(to: b)
            guard len > 0 else { continue }
            var ts: [Double] = [0]
            var d = interval
            while d < len { ts.append(d / len); d += interval }
            ts.append(contentsOf: edgeCrossings(a, b))
            ts.sort()
            var lastT = -1.0
            for t in ts where t - lastT > 1e-9 {
                lastT = t
                let p = a.interpolated(to: b, t: t)
                if let z = elevation(at: p) { out.append(ProfileSample(station: station + t * len, elevation: z)) }
            }
            if i == path.count - 2, let z = elevation(at: b) { out.append(ProfileSample(station: station + len, elevation: z)) }
            station += len
        }
        return out
    }

    /// Parameters along a–b where TIN edges are crossed.
    func edgeCrossings(_ a: Point2D, _ b: Point2D) -> [Double] {
        var ts: [Double] = []
        guard let sb = Bounds2D(points: [a, b]) else { return ts }
        let (x0, y0) = cell(for: Point2D(x: sb.minX, y: sb.minY))
        let (x1, y1) = cell(for: Point2D(x: sb.maxX, y: sb.maxY))
        var seen = Set<Int>()
        let d = b - a
        for cy in y0...y1 {
            for cx in x0...x1 {
                for ti in grid[cy * cellsX + cx] where !seen.contains(ti) {
                    seen.insert(ti)
                    let t = surface.triangles[ti]
                    let vs = [surface.vertices[t.a].plan, surface.vertices[t.b].plan, surface.vertices[t.c].plan]
                    for k in 0..<3 {
                        let p = vs[k], q = vs[(k + 1) % 3]
                        let e = q - p
                        let denom = d.cross(e)
                        guard abs(denom) > 1e-18 else { continue }
                        let tt = (p - a).cross(e) / denom
                        let uu = (p - a).cross(d) / denom
                        if tt > 0, tt < 1, uu >= 0, uu <= 1 { ts.append(tt) }
                    }
                }
            }
        }
        return ts
    }
}
