import Foundation

/// A contour polyline at one elevation.
public struct Contour: Hashable, Sendable {
    public var elevation: Double
    public var points: [Point2D]
    public var isMajor: Bool
}

/// Extracts contours from a TIN by marching each triangle at every level,
/// then chaining segments into polylines.
public enum ContourBuilder {
    public static func contours(for surface: TinSurface, minorInterval: Double, majorInterval: Double) -> [Contour] {
        guard let range = surface.elevationRange, minorInterval > 0 else { return [] }
        var levels: [Double] = []
        var z = (range.lowerBound / minorInterval).rounded(.up) * minorInterval
        if z <= range.lowerBound { z += minorInterval }
        while z < range.upperBound {
            levels.append(z)
            z += minorInterval
            if levels.count > 5000 { break }
        }
        var out: [Contour] = []
        for level in levels {
            let segs = segments(surface: surface, level: level)
            let chains = chain(segs)
            let isMajor = majorInterval > 0 && abs(level / majorInterval - (level / majorInterval).rounded()) < 1e-6
            for c in chains { out.append(Contour(elevation: level, points: c, isMajor: isMajor)) }
        }
        return out
    }

    struct Key: Hashable {
        let x: Int64, y: Int64
        init(_ p: Point2D) { x = Int64((p.x * 1000).rounded()); y = Int64((p.y * 1000).rounded()) }
    }

    static func segments(surface: TinSurface, level: Double) -> [(Point2D, Point2D)] {
        var segs: [(Point2D, Point2D)] = []
        for t in surface.triangles {
            let v = [surface.vertices[t.a], surface.vertices[t.b], surface.vertices[t.c]]
            let zmin = min(v[0].z, v[1].z, v[2].z), zmax = max(v[0].z, v[1].z, v[2].z)
            if level < zmin || level > zmax || zmin == zmax { continue }
            var pts: [Point2D] = []
            for k in 0..<3 {
                let p = v[k], q = v[(k + 1) % 3]
                if (p.z < level && q.z >= level) || (q.z < level && p.z >= level) {
                    let t = (level - p.z) / (q.z - p.z)
                    pts.append(Point2D(x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t))
                }
            }
            if pts.count == 2, pts[0] != pts[1] { segs.append((pts[0], pts[1])) }
        }
        return segs
    }

    static func chain(_ segs: [(Point2D, Point2D)]) -> [[Point2D]] {
        var adjacency: [Key: [Int]] = [:]
        for (i, s) in segs.enumerated() {
            adjacency[Key(s.0), default: []].append(i)
            adjacency[Key(s.1), default: []].append(i)
        }
        var used = [Bool](repeating: false, count: segs.count)
        var chains: [[Point2D]] = []
        for i in 0..<segs.count where !used[i] {
            used[i] = true
            var chain = [segs[i].0, segs[i].1]
            // Extend forward.
            var endKey = Key(segs[i].1)
            while let next = adjacency[endKey]?.first(where: { !used[$0] }) {
                used[next] = true
                let s = segs[next]
                let p = Key(s.0) == endKey ? s.1 : s.0
                chain.append(p); endKey = Key(p)
            }
            // Extend backward.
            var startKey = Key(segs[i].0)
            while let prev = adjacency[startKey]?.first(where: { !used[$0] }) {
                used[prev] = true
                let s = segs[prev]
                let p = Key(s.0) == startKey ? s.1 : s.0
                chain.insert(p, at: 0); startKey = Key(p)
            }
            chains.append(chain)
        }
        return chains
    }
}
