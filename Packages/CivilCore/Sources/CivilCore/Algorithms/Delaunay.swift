import Foundation

/// Bowyer–Watson Delaunay triangulation with triangle adjacency and a walking
/// point locator. Builds the TIN the same way Civil 3D's "Create Surface from
/// point group" does: every point becomes a vertex, duplicates in plan are
/// dropped (Civil 3D's default duplicate-point resolution is "use last"),
/// and optionally hull edges longer than a maximum length are trimmed.
public enum DelaunayTriangulator {
    public struct Result: Sendable {
        public var vertices: [Point3D]
        public var triangles: [TinTriangle]
    }

    public static func triangulate(_ input: [Point3D], maximumTriangleLength: Double? = nil) -> Result {
        // Dedupe in plan, keeping the last elevation.
        var seen: [Point2D: Int] = [:]
        var vertices: [Point3D] = []
        for p in input {
            let key = Point2D(x: p.x, y: p.y)
            if let idx = seen[key] {
                vertices[idx] = p
            } else {
                seen[key] = vertices.count
                vertices.append(p)
            }
        }
        guard vertices.count >= 3 else { return Result(vertices: vertices, triangles: []) }

        var mesh = Mesh(points: vertices.map(\.plan))
        // Insert in a spatially coherent order (Hilbert-ish via sorting by a
        // coarse grid) so the walk from the last triangle is short.
        let order = insertionOrder(mesh.points.dropLast(3).map { $0 }, bounds: mesh.bounds)
        for i in order { mesh.insert(i) }
        var tris = mesh.finish()

        if let maxLen = maximumTriangleLength, maxLen > 0 {
            tris = trimLongHullEdges(tris, vertices: vertices, maxLen: maxLen)
        }
        return Result(vertices: vertices, triangles: tris)
    }

    static func insertionOrder(_ points: [Point2D], bounds: Bounds2D) -> [Int] {
        let n = points.count
        let cells = max(1, Int(Double(n).squareRoot() / 2))
        let w = max(bounds.width, 1e-9), h = max(bounds.height, 1e-9)
        func key(_ p: Point2D) -> Int {
            let cx = min(cells - 1, Int((p.x - bounds.minX) / w * Double(cells)))
            let cy = min(cells - 1, Int((p.y - bounds.minY) / h * Double(cells)))
            // Serpentine row order keeps consecutive cells adjacent.
            return cy * cells + ((cy % 2 == 0) ? cx : (cells - 1 - cx))
        }
        return (0..<n).sorted { key(points[$0]) < key(points[$1]) }
    }

    /// Removes triangles on the hull whose longest edge exceeds `maxLen`,
    /// repeating until stable (the Civil 3D "maximum triangle length" option).
    static func trimLongHullEdges(_ tris: [TinTriangle], vertices: [Point3D], maxLen: Double) -> [TinTriangle] {
        var current = tris
        while true {
            var edgeCount: [Edge: Int] = [:]
            for t in current {
                for e in [Edge(t.a, t.b), Edge(t.b, t.c), Edge(t.c, t.a)] { edgeCount[e, default: 0] += 1 }
            }
            var next: [TinTriangle] = []
            var removed = false
            for t in current {
                let edges = [Edge(t.a, t.b), Edge(t.b, t.c), Edge(t.c, t.a)]
                var drop = false
                for e in edges where edgeCount[e] == 1 {
                    if vertices[e.i].plan.distance(to: vertices[e.j].plan) > maxLen { drop = true; break }
                }
                if drop { removed = true } else { next.append(t) }
            }
            current = next
            if !removed { break }
        }
        return current
    }

    struct Edge: Hashable {
        let i: Int, j: Int
        init(_ a: Int, _ b: Int) { i = min(a, b); j = max(a, b) }
    }

    // MARK: - Mesh

    struct Tri {
        var v: (Int, Int, Int)
        /// Neighbour across the edge opposite each vertex (n.0 is across edge v1–v2).
        var n: (Int, Int, Int)
        var alive = true
        var cc: Point2D = .zero
        var r2: Double = 0
    }

    struct Mesh {
        var points: [Point2D]
        var tris: [Tri] = []
        var bounds: Bounds2D
        var lastTri = 0
        let superStart: Int

        init(points input: [Point2D]) {
            var pts = input
            let b = Bounds2D(points: input)!
            bounds = b
            let span = max(b.width, b.height, 1) * 50
            let c = b.center
            superStart = pts.count
            pts.append(Point2D(x: c.x - span, y: c.y - span))
            pts.append(Point2D(x: c.x + span, y: c.y - span))
            pts.append(Point2D(x: c.x, y: c.y + span))
            points = pts
            var t = Tri(v: (superStart, superStart + 1, superStart + 2), n: (-1, -1, -1))
            Mesh.updateCircle(&t, points)
            tris = [t]
        }

        static func updateCircle(_ t: inout Tri, _ pts: [Point2D]) {
            let a = pts[t.v.0], b = pts[t.v.1], c = pts[t.v.2]
            let d = 2 * (a.x * (b.y - c.y) + b.x * (c.y - a.y) + c.x * (a.y - b.y))
            if abs(d) < 1e-18 { t.cc = a; t.r2 = .infinity; return }
            let a2 = a.x * a.x + a.y * a.y, b2 = b.x * b.x + b.y * b.y, c2 = c.x * c.x + c.y * c.y
            let ux = (a2 * (b.y - c.y) + b2 * (c.y - a.y) + c2 * (a.y - b.y)) / d
            let uy = (a2 * (c.x - b.x) + b2 * (a.x - c.x) + c2 * (b.x - a.x)) / d
            t.cc = Point2D(x: ux, y: uy)
            t.r2 = (a.x - ux) * (a.x - ux) + (a.y - uy) * (a.y - uy)
        }

        func inCircle(_ ti: Int, _ p: Point2D) -> Bool {
            let t = tris[ti]
            let dx = p.x - t.cc.x, dy = p.y - t.cc.y
            return dx * dx + dy * dy <= t.r2 * (1 + 1e-12)
        }

        static func orient(_ a: Point2D, _ b: Point2D, _ p: Point2D) -> Double {
            (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x)
        }

        /// Walks from `lastTri` to the triangle containing `p`.
        func locate(_ p: Point2D) -> Int {
            var ti = lastTri
            if !tris[ti].alive { ti = tris.lastIndex(where: { $0.alive }) ?? 0 }
            var steps = 0
            while steps < tris.count * 2 {
                steps += 1
                let t = tris[ti]
                let a = points[t.v.0], b = points[t.v.1], c = points[t.v.2]
                if Mesh.orient(a, b, p) < 0 { if t.n.2 >= 0 { ti = t.n.2; continue } }
                if Mesh.orient(b, c, p) < 0 { if t.n.0 >= 0 { ti = t.n.0; continue } }
                if Mesh.orient(c, a, p) < 0 { if t.n.1 >= 0 { ti = t.n.1; continue } }
                return ti
            }
            // Fallback: brute force.
            for (i, t) in tris.enumerated() where t.alive {
                let a = points[t.v.0], b = points[t.v.1], c = points[t.v.2]
                if Mesh.orient(a, b, p) >= 0, Mesh.orient(b, c, p) >= 0, Mesh.orient(c, a, p) >= 0 { return i }
            }
            return ti
        }

        mutating func insert(_ pi: Int) {
            let p = points[pi]
            let start = locate(p)
            // Grow the cavity: all connected triangles whose circumcircle contains p.
            var cavity: [Int] = []
            var visited = Set<Int>()
            var stack = [start]
            while let ti = stack.popLast() {
                if visited.contains(ti) || ti < 0 || !tris[ti].alive { continue }
                visited.insert(ti)
                if ti == start || inCircle(ti, p) {
                    cavity.append(ti)
                    let n = tris[ti].n
                    stack.append(n.0); stack.append(n.1); stack.append(n.2)
                }
            }
            let cavitySet = Set(cavity)
            // Boundary edges of the cavity, with their outer neighbour.
            var boundary: [(Int, Int, Int)] = []  // (va, vb, outerNeighbour)
            for ti in cavity {
                let t = tris[ti]
                let edges = [(t.v.1, t.v.2, t.n.0), (t.v.2, t.v.0, t.n.1), (t.v.0, t.v.1, t.n.2)]
                for (a, b, nb) in edges where nb < 0 || !cavitySet.contains(nb) {
                    boundary.append((a, b, nb))
                }
                tris[ti].alive = false
            }
            // Create new triangles fanning from p.
            var newIdx: [Int] = []
            var edgeToTri: [Int: Int] = [:]  // vertex a of edge (a,b) -> new tri index; edges are oriented
            for (a, b, nb) in boundary {
                var t = Tri(v: (a, b, pi), n: (-1, -1, nb))
                // Ensure CCW orientation.
                if Mesh.orient(points[a], points[b], p) < 0 {
                    t.v = (b, a, pi)
                }
                Mesh.updateCircle(&t, points)
                let idx = tris.count
                tris.append(t)
                newIdx.append(idx)
                // Fix outer neighbour's pointer back to us.
                if nb >= 0 { replaceNeighbour(of: nb, matching: Set([a, b]), with: idx) }
                edgeToTri[t.v.0] = idx  // edge from v0 to v1, keyed by start vertex
            }
            // Link new triangles to each other: tri with edge (a,b) has p-edges (b,p) and (p,a).
            // Neighbour across edge (b,p) [opposite v0=a] is the tri starting at b.
            // Neighbour across edge (p,a) [opposite v1=b] is the tri ending at a, i.e. whose v1 == a.
            var endToTri: [Int: Int] = [:]
            for idx in newIdx { endToTri[tris[idx].v.1] = idx }
            for idx in newIdx {
                let t = tris[idx]
                tris[idx].n.0 = edgeToTri[t.v.1] ?? -1
                tris[idx].n.1 = endToTri[t.v.0] ?? -1
            }
            lastTri = newIdx.last ?? lastTri
        }

        mutating func replaceNeighbour(of ti: Int, matching verts: Set<Int>, with newIdx: Int) {
            let t = tris[ti]
            if Set([t.v.1, t.v.2]) == verts { tris[ti].n.0 = newIdx }
            else if Set([t.v.2, t.v.0]) == verts { tris[ti].n.1 = newIdx }
            else if Set([t.v.0, t.v.1]) == verts { tris[ti].n.2 = newIdx }
        }

        func finish() -> [TinTriangle] {
            var out: [TinTriangle] = []
            for t in tris where t.alive {
                if t.v.0 >= superStart || t.v.1 >= superStart || t.v.2 >= superStart { continue }
                out.append(TinTriangle(t.v.0, t.v.1, t.v.2))
            }
            return out
        }
    }
}
