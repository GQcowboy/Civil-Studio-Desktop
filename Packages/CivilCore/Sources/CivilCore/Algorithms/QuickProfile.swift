import Foundation

/// A plan polyline measured by distance along it: the path of a quick
/// profile (Civil 3D's CreateQuickProfile samples surfaces along a drawn
/// line, polyline or superline into a temporary profile view).
public struct PolylinePath: Hashable, Sendable {
    public var points: [Point2D]
    /// Cumulative distance to each vertex.
    public var stations: [Double]

    public init(_ points: [Point2D]) {
        var pts: [Point2D] = []
        for p in points where pts.last.map({ $0.distance(to: p) > 1e-9 }) ?? true { pts.append(p) }
        self.points = pts
        var s = [0.0]
        for i in 1..<Swift.max(pts.count, 1) { s.append(s[i - 1] + pts[i - 1].distance(to: pts[i])) }
        stations = s
    }

    public var length: Double { stations.last ?? 0 }
    public var isValid: Bool { points.count >= 2 && length > 1e-9 }

    /// Point and unit direction at a distance along the path (clamped to the ends).
    public func point(at s: Double) -> (Point2D, Vector2D)? {
        guard isValid else { return nil }
        let d = Swift.min(Swift.max(s, 0), length)
        var i = 0
        while i < points.count - 2, stations[i + 1] < d { i += 1 }
        let a = points[i], b = points[i + 1]
        let seg = Swift.max(stations[i + 1] - stations[i], 1e-12)
        let t = (d - stations[i]) / seg
        let dir = (b - a) * (1 / seg)
        return (a + dir * (t * seg), dir)
    }

    /// Distance along the path and signed offset (positive right) of a plan
    /// point, measured on the nearest segment.
    public func stationOffset(of p: Point2D) -> (station: Double, offset: Double)? {
        guard isValid else { return nil }
        var best: (Double, Double, Double)? = nil
        for i in 0..<(points.count - 1) {
            let a = points[i], b = points[i + 1]
            let seg = Swift.max(stations[i + 1] - stations[i], 1e-12)
            let dir = (b - a) * (1 / seg)
            let v = p - a
            let along = Swift.min(Swift.max(v.dx * dir.dx + v.dy * dir.dy, 0), seg)
            let q = a + dir * along
            let dist = q.distance(to: p)
            if best == nil || dist < best!.0 {
                let cross = dir.dx * v.dy - dir.dy * v.dx
                best = (dist, stations[i] + along, cross >= 0 ? -dist : dist)
            }
        }
        return best.map { ($0.1, $0.2) }
    }
}

public enum QuickProfileGeometry {
    /// Samples a surface along the path every `interval` (and at every vertex):
    /// runs of consecutive samples, split where the surface has no elevation,
    /// each as (distance along the path, elevation).
    public static func samples(path: PolylinePath, surface: SurfaceQuery, interval: Double) -> [[SectionSample]] {
        guard path.isValid else { return [] }
        let step = Swift.max(interval, 1e-6)
        var stations: [Double] = []
        var s = 0.0
        while s < path.length { stations.append(s); s += step }
        stations.append(path.length)
        stations.append(contentsOf: path.stations)
        stations.sort()
        var runs: [[SectionSample]] = []
        var run: [SectionSample] = []
        var last = -Double.infinity
        for st in stations where st - last > 1e-9 {
            last = st
            guard let (p, _) = path.point(at: st) else { continue }
            if let z = surface.elevation(at: p) {
                run.append(SectionSample(offset: st, elevation: z))
            } else if !run.isEmpty {
                runs.append(run); run = []
            }
        }
        if !run.isEmpty { runs.append(run) }
        return runs
    }
}
