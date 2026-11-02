import Foundation

/// Builds a TIN from a surface definition: point groups, survey points,
/// drawing points, and superlines or drawing lines as breaklines whose
/// segments are enforced as triangle edges (a constrained Delaunay
/// triangulation, as Civil 3D's Definition ▸ Breaklines).
public enum SurfaceBuilder {
    public struct Result: Sendable {
        public var vertices: [Point3D]
        public var triangles: [TinTriangle]
        public var pointCount: Int
        public var breaklineSegments: Int
        public var enforcedSegments: Int
        public var warnings: [String]
    }

    public static func build(definition: [SurfaceDefinitionItem], project p: Project, maximumTriangleLength: Double?) -> Result {
        var points: [Point3D] = []
        var breaklines: [[Point3D]] = []
        var warnings: [String] = []
        for item in definition {
            switch item {
            case .pointGroup(let gid):
                if let g = p.pointGroup(id: gid) { points += g.members(in: p.points).map(\.location) } else { warnings.append("A point group in the definition no longer exists.") }
            case .points(let numbers):
                let set = Set(numbers)
                points += p.points.filter { set.contains($0.number) }.map(\.location)
            case .breakline(let sid, let lid):
                if let fl = p.site(id: sid)?.featureLine(id: lid), fl.points.count >= 2 {
                    var pts = fl.points
                    if fl.closed, let f = pts.first { pts.append(f) }
                    breaklines.append(pts)
                } else { warnings.append("A breakline superline in the definition no longer exists.") }
            case .entityBreakline(let eid):
                if let e = p.entity(id: eid), !e.segments.isEmpty {
                    var pts = e.polylinePoints(chordTolerance: 0.05).map { Point3D(x: $0.x, y: $0.y, z: e.elevation) }
                    if e.isClosed, let f = pts.first { pts.append(f) }
                    if pts.count >= 2 { breaklines.append(pts) }
                } else { warnings.append("A breakline entity in the definition no longer exists.") }
            case .entityPoints(let ids):
                for id in ids {
                    guard let e = p.entity(id: id) else { continue }
                    if case .point(let q) = e.geometry { points.append(Point3D(x: q.x, y: q.y, z: e.elevation)) }
                    else { points += e.polylinePoints(chordTolerance: 0.05).map { Point3D(x: $0.x, y: $0.y, z: e.elevation) } }
                }
            }
        }
        for b in breaklines { points += b }
        let pointCount = points.count
        guard points.count >= 3 else { return Result(vertices: points, triangles: [], pointCount: pointCount, breaklineSegments: 0, enforcedSegments: 0, warnings: warnings + ["Fewer than 3 points."]) }
        let r = DelaunayTriangulator.triangulate(points, maximumTriangleLength: nil)
        var tris = r.triangles
        var index: [Point2D: Int] = [:]
        for (i, v) in r.vertices.enumerated() { index[v.plan] = i }
        var segments: [(Int, Int)] = []
        for b in breaklines {
            for i in 1..<b.count {
                guard let s = index[b[i - 1].plan], let e = index[b[i].plan], s != e else { continue }
                segments.append((s, e))
            }
        }
        var enforced = 0, total = segments.count
        if !segments.isEmpty {
            let outcome = ConstrainedEdges.enforce(segments, vertices: r.vertices.map(\.plan), triangles: &tris)
            enforced = outcome.enforced; total = outcome.total
            if outcome.failed > 0 { warnings.append("\(outcome.failed) breakline segment(s) could not be enforced.") }
        }
        if let maxLen = maximumTriangleLength, maxLen > 0 {
            tris = DelaunayTriangulator.trimLongHullEdges(tris, vertices: r.vertices, maxLen: maxLen)
        }
        return Result(vertices: r.vertices, triangles: tris, pointCount: pointCount, breaklineSegments: total, enforcedSegments: enforced, warnings: warnings)
    }
}

/// Forces segments to be triangle edges by flipping the edges they cross
/// (Sloan's constrained Delaunay insertion). Vertices lying on a segment
/// split it.
public enum ConstrainedEdges {
    public struct Outcome: Sendable { public var enforced: Int; public var failed: Int; public var total: Int }

    typealias Edge = DelaunayTriangulator.Edge

    static func orient(_ a: Point2D, _ b: Point2D, _ p: Point2D) -> Double { (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x) }

    /// Segments cross properly: endpoints strictly on opposite sides of each other.
    static func cross(_ a: Point2D, _ b: Point2D, _ c: Point2D, _ d: Point2D) -> Bool {
        let d1 = orient(a, b, c), d2 = orient(a, b, d), d3 = orient(c, d, a), d4 = orient(c, d, b)
        return ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) && ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0))
    }

    public static func enforce(_ segments: [(Int, Int)], vertices: [Point2D], triangles: inout [TinTriangle]) -> Outcome {
        // Edge → triangle indices.
        var edgeTris: [Edge: [Int]] = [:]
        func link(_ ti: Int) { let t = triangles[ti]; for e in [Edge(t.a, t.b), Edge(t.b, t.c), Edge(t.c, t.a)] { edgeTris[e, default: []].append(ti) } }
        func unlink(_ ti: Int) { let t = triangles[ti]; for e in [Edge(t.a, t.b), Edge(t.b, t.c), Edge(t.c, t.a)] { edgeTris[e]?.removeAll { $0 == ti }; if edgeTris[e]?.isEmpty == true { edgeTris[e] = nil } } }
        for i in triangles.indices { link(i) }
        let b = Bounds2D(points: vertices) ?? Bounds2D(minX: 0, minY: 0, maxX: 1, maxY: 1)
        let tol = max(b.width, b.height, 1) * 1e-9

        // Split segments at vertices lying on them.
        var work: [(Int, Int)] = []
        for (s, e) in segments {
            let a = vertices[s], c = vertices[e]
            let len = a.distance(to: c)
            guard len > tol else { continue }
            var onLine: [(Double, Int)] = []
            for (vi, v) in vertices.enumerated() where vi != s && vi != e {
                let t = ((v.x - a.x) * (c.x - a.x) + (v.y - a.y) * (c.y - a.y)) / (len * len)
                guard t > 1e-9, t < 1 - 1e-9 else { continue }
                let q = Point2D(x: a.x + (c.x - a.x) * t, y: a.y + (c.y - a.y) * t)
                if q.distance(to: v) <= tol { onLine.append((t, vi)) }
            }
            let chain = [s] + onLine.sorted { $0.0 < $1.0 }.map(\.1) + [e]
            for i in 1..<chain.count { work.append((chain[i - 1], chain[i])) }
        }

        var enforced = 0, failed = 0
        for (s, e) in work {
            if edgeTris[Edge(s, e)] != nil { enforced += 1; continue }
            let a = vertices[s], c = vertices[e]
            // Crossing edges, in a queue.
            var queue: [Edge] = []
            for (edge, tis) in edgeTris where tis.count == 2 && edge.i != s && edge.j != s && edge.i != e && edge.j != e {
                if cross(a, c, vertices[edge.i], vertices[edge.j]) { queue.append(edge) }
            }
            var guardCount = 0
            var ok = true
            while let edge = queue.first {
                queue.removeFirst()
                guardCount += 1
                if guardCount > 50 * max(queue.count, 1) + 1000 { ok = false; break }
                guard let tis = edgeTris[edge], tis.count == 2 else { continue }
                let t1 = triangles[tis[0]], t2 = triangles[tis[1]]
                let u = edge.i, v = edge.j
                let pOpp = [t1.a, t1.b, t1.c].first { $0 != u && $0 != v }!
                let qOpp = [t2.a, t2.b, t2.c].first { $0 != u && $0 != v }!
                // The flip is valid only when the quad is convex (the diagonals cross).
                guard cross(vertices[u], vertices[v], vertices[pOpp], vertices[qOpp]) else { queue.append(edge); continue }
                unlink(tis[0]); unlink(tis[1])
                var n1 = TinTriangle(u, qOpp, pOpp), n2 = TinTriangle(v, pOpp, qOpp)
                if orient(vertices[n1.a], vertices[n1.b], vertices[n1.c]) < 0 { n1 = TinTriangle(n1.a, n1.c, n1.b) }
                if orient(vertices[n2.a], vertices[n2.b], vertices[n2.c]) < 0 { n2 = TinTriangle(n2.a, n2.c, n2.b) }
                triangles[tis[0]] = n1; triangles[tis[1]] = n2
                link(tis[0]); link(tis[1])
                let newEdge = Edge(pOpp, qOpp)
                if newEdge != Edge(s, e), pOpp != s, pOpp != e, qOpp != s, qOpp != e, cross(a, c, vertices[pOpp], vertices[qOpp]) { queue.append(newEdge) }
            }
            if ok, edgeTris[Edge(s, e)] != nil { enforced += 1 } else { failed += 1 }
        }
        return Outcome(enforced: enforced, failed: failed, total: work.count)
    }
}
